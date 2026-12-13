# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AgentRules.Verifier do
  @moduledoc """
  Refuses at compile time a rule of `MishkaAutomation.Hub.AgentRules` that would not hold or
  would open a door: on a resource without `Ash.Policy.Authorizer`, on an action the resource
  does not have, or on an action no policy of the resource's own covers (the rule's policy ends
  in `authorize_if always()`, so it would be the only one that applies and let everyone through).
  """

  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier
  alias Spark.Error.DslError

  @impl true
  def verify(dsl) do
    module = Verifier.get_persisted(dsl, :module)
    rules = Verifier.get_entities(dsl, [:agent_rules])
    authorizers = Verifier.get_persisted(dsl, :authorizers, [])

    with :ok <- authorized(rules, authorizers, module) do
      actions = dsl |> Verifier.get_entities([:actions]) |> Map.new(&{&1.name, &1})
      own = dsl |> Verifier.get_entities([:policies]) |> Enum.reject(&agent_policy?/1)

      rules
      |> Enum.flat_map(fn rule -> Enum.map(rule.actions, &{rule, &1}) end)
      |> Enum.find_value(:ok, fn {_rule, name} ->
        problem(Map.get(actions, name), name, own, module)
      end)
    end
  end

  defp authorized([], _authorizers, _module), do: :ok

  defp authorized(_rules, authorizers, module) do
    case Ash.Policy.Authorizer in authorizers do
      true ->
        :ok

      false ->
        {:error,
         DslError.exception(
           module: module,
           path: [:agent_rules],
           message: "agent_rules need `authorizers: [Ash.Policy.Authorizer]`."
         )}
    end
  end

  defp problem(nil, name, _own, module),
    do:
      {:error,
       DslError.exception(
         module: module,
         path: [:agent_rules, :rule],
         message: "agent_rules: #{inspect(module)} has no action #{inspect(name)}."
       )}

  defp problem(action, name, own, module) do
    case Enum.any?(own, &covers?(&1, action)) do
      true ->
        nil

      false ->
        {:error,
         DslError.exception(
           module: module,
           path: [:agent_rules, :rule],
           message:
             "agent_rules: no policy of #{inspect(module)} covers #{inspect(name)}; a rule only forbids, so it needs one."
         )}
    end
  end

  defp agent_policy?(%{policies: checks}),
    do:
      Enum.any?(
        List.wrap(checks),
        &match?(%{check_module: MishkaAutomation.Hub.Checks.Agent}, &1)
      )

  defp agent_policy?(_policy_group), do: false

  # A policy covers the action unless every condition is an action or type check that names
  # another; any other condition (always(), an actor check) may apply, so it counts.
  defp covers?(%{condition: conditions, bypass?: bypass?}, action) when bypass? != true do
    Enum.all?(List.wrap(conditions), fn
      {Ash.Policy.Check.Action, opts} -> action.name in List.wrap(opts[:action])
      {Ash.Policy.Check.ActionType, opts} -> action.type in List.wrap(opts[:type])
      _other -> true
    end)
  end

  defp covers?(_bypass_or_group, _action), do: false
end
