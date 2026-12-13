# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AgentRules.Transformer do
  @moduledoc """
  Puts one policy before every other policy of the resource for each rule of
  `MishkaAutomation.Hub.AgentRules`: `forbid_if {MishkaAutomation.Hub.Checks.Agent, cap: cap}`,
  then `authorize_if always()`, on the rule's actions. First, so no bypass skips it (stage 0 of
  #193: a forbid after a bypass that passes is never read). It also keeps the rules by action
  (`MishkaAutomation.Hub.AgentRules.Info.rule/2`).

  With `open [...]`, one more policy goes first of all: for a call through an MCP open to anyone
  of any other action (`{MishkaAutomation.Hub.Checks.Anyone, except: open}`), `forbid_if
  always()`. Its condition holds only for such a call, so it never lets anyone else through. The
  list is kept too (`MishkaAutomation.Hub.AgentRules.Info.open/1`).
  """

  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @impl true
  def transform(dsl) do
    rules = Transformer.get_entities(dsl, [:agent_rules])

    by_action =
      for rule <- rules, action <- rule.actions, into: %{}, do: {action, rule}

    rules
    |> Enum.reverse()
    |> Enum.reduce_while({:ok, dsl}, fn rule, {:ok, dsl} ->
      case policy(rule) do
        {:ok, policy} -> {:cont, {:ok, Transformer.add_entity(dsl, [:policies], policy)}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> walled(Transformer.get_option(dsl, [:agent_rules], :open, []))
    |> case do
      {:ok, dsl} -> {:ok, Transformer.persist(dsl, :mishka_automation_agent_rules, by_action)}
      error -> error
    end
  end

  defp walled({:ok, dsl}, []), do: {:ok, dsl}

  defp walled({:ok, dsl}, open) do
    with {:ok, forbid} <-
           Transformer.build_entity(Ash.Policy.Authorizer, [:policies, :policy], :forbid_if,
             check: {Ash.Policy.Check.Static, result: true}
           ),
         {:ok, policy} <-
           Transformer.build_entity(Ash.Policy.Authorizer, [:policies], :policy,
             condition: [{MishkaAutomation.Hub.Checks.Anyone, except: open}],
             description: "A stranger on an open MCP calls only #{inspect(open)}",
             policies: [forbid]
           ) do
      dsl = Transformer.add_entity(dsl, [:policies], policy)
      {:ok, Transformer.persist(dsl, :mishka_automation_open_actions, open)}
    end
  end

  defp walled(error, _open), do: error

  defp policy(rule) do
    with {:ok, forbid} <-
           Transformer.build_entity(Ash.Policy.Authorizer, [:policies, :policy], :forbid_if,
             check: {MishkaAutomation.Hub.Checks.Agent, cap: rule.cap}
           ),
         {:ok, allow} <-
           Transformer.build_entity(Ash.Policy.Authorizer, [:policies, :policy], :authorize_if,
             check: {Ash.Policy.Check.Static, result: true}
           ) do
      Transformer.build_entity(Ash.Policy.Authorizer, [:policies], :policy,
        condition: [{Ash.Policy.Check.Action, action: rule.actions}],
        description: "What an agent may do through the MCP hub: #{rule.cap}",
        policies: [forbid, allow]
      )
    end
  end
end
