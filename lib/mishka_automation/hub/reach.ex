# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Reach do
  @moduledoc """
  Whether a caller certainly cannot run an action, read from the action's own policies with no
  query (#201, ADR 0030): the catalogue leaves such a derived tool out, so a staff member finds
  only what their permissions may pass, as the admin shows them only their areas.

      plan = Reach.plan(MishkaCmsCore.Runtime.Redirect, :create)
      Reach.refused?(plan, user_with_only_the_blog)  #=> true
      Reach.refused?(plan, user_with_redirects)      #=> false

  `plan/2` keeps, once when the catalogue builds, every policy of the resource that may apply to
  the action: its condition is read without a caller (`always()`, `action(...)` and
  `action_type(...)` are known; any other condition may hold). `refused?/2` then runs each
  policy's checks for the caller, knowing only what needs no record and no query: a static
  answer, the action and its type, `MishkaCmsCore.Accounts.Checks.AccessPermissions` (the
  dashboard's surface, as a hub call has), `actor_present()`, `actor_attribute_equals(...)` for
  a site user (a master's actor in a site is not the user itself), and what is never true of a call
  made by the door itself: `accessing_from(...)`, and that the sign-in library or the job queue
  runs the action (`AshAuthentication.Checks.AshAuthenticationInteraction`,
  `AshOban.Checks.AshObanInteraction`). Any other check may pass or fail.

  The answer is "refused" only when a policy that certainly applies certainly forbids, and no
  bypass before it may pass: anything the plan cannot tell is left to the action's policies when
  the call runs, so a tool is never hidden from someone who could run it. It is a convenience;
  the wall is still the policy, run with the caller on every call.
  """

  alias Ash.Policy.Check
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  # What the door's own call never is: from another resource, the sign-in library's or a job's.
  @never [
    Check.AccessingFrom,
    AshAuthentication.Checks.AshAuthenticationInteraction,
    AshOban.Checks.AshObanInteraction
  ]

  @typedoc "A policy kept for one action: whether it is a bypass, whether it applies, its checks."
  @type step ::
          {bypass? :: boolean(), :yes | :maybe,
           [{atom(), module() | :known, keyword() | boolean()}]}

  @doc """
  The policies of `resource` that may apply to `action` (an action's name), each as a `step`, in
  their order; `[]` for a resource with no policies or an action it does not have. No query.
  """
  @spec plan(module(), atom() | nil) :: [step()]
  def plan(_resource, nil), do: []

  def plan(resource, name) do
    case Ash.Resource.Info.action(resource, name) do
      nil -> []
      action -> resource |> Ash.Policy.Info.policies() |> Enum.flat_map(&step(&1, action))
    end
  end

  defp step(policy, action) do
    case applies(policy.condition, action) do
      :no -> []
      applies -> [{policy.bypass? == true, applies, checks(policy.policies, action)}]
    end
  end

  # A check about the action itself is answered now, once: it is the same for every caller.
  defp checks(checks, action) do
    Enum.map(checks, fn check ->
      case known(check.check_module, check.check_opts, action) do
        :unknown -> {check.type, check.check_module, check.check_opts}
        answer -> {check.type, :known, answer}
      end
    end)
  end

  defp applies(conditions, action) do
    conditions
    |> List.wrap()
    |> Enum.map(fn {module, opts} -> known(module, opts, action) end)
    |> Enum.reduce(:yes, fn
      _known, :no -> :no
      false, _held -> :no
      true, held -> held
      :unknown, _held -> :maybe
    end)
  end

  @doc """
  Whether `user` certainly cannot run the action `plan` was made for: a policy that certainly
  applies certainly forbids, with no bypass before it that may pass. No query.
  """
  @spec refused?([step()] | nil, map() | nil) :: boolean()
  def refused?(plan, user) when is_list(plan), do: walk(plan, user, false)
  def refused?(_plan, _user), do: false

  @doc """
  The permissions one of which `user` must hold and holds none of, by the first policy of `plan`
  that fails for want of one; `[]` when none does. For a call the policies refused, so the
  sentence says what is missing. No query.
  """
  @spec missing([step()], map() | nil) :: [String.t()]
  def missing(plan, user) do
    Enum.find_value(plan, [], fn {bypass?, _applies, checks} ->
      with false <- bypass?,
           :fail <- outcome(checks, user),
           [_one | _more] = names <- wanted(checks),
           do: names,
           else: (_other -> nil)
    end)
  end

  # The dashboard's names: a hub call comes from that surface.
  defp wanted(checks) do
    for {:authorize_if, AccessPermissions, opts} <- checks,
        name <- List.wrap(opts[:permissions]),
        is_binary(name) and not String.starts_with?(name, "admin:api"),
        uniq: true,
        do: name
  end

  defp walk([], _user, _open?), do: false

  defp walk([{true, applies, checks} | rest], user, open?) do
    case {applies, outcome(checks, user)} do
      {:yes, :pass} -> false
      {_applies, :fail} -> walk(rest, user, open?)
      _may_pass -> walk(rest, user, true)
    end
  end

  defp walk([{false, :yes, checks} | rest], user, open?) do
    case {outcome(checks, user), open?} do
      {:fail, false} -> true
      _passes_or_open -> walk(rest, user, open?)
    end
  end

  defp walk([_maybe | rest], user, open?), do: walk(rest, user, open?)

  # A policy's checks in order, as Ash runs them: the first that decides wins, none forbids. A
  # check the plan cannot tell makes the policy one that may pass.
  defp outcome([], _user), do: :fail

  defp outcome([{type, module, opts} | rest], user) do
    case {type, held(module, opts, user)} do
      {_type, :unknown} -> :maybe
      {:authorize_if, true} -> :pass
      {:authorize_unless, false} -> :pass
      {:forbid_if, true} -> :fail
      {:forbid_unless, false} -> :fail
      _goes_on -> outcome(rest, user)
    end
  end

  defp held(:known, answer, _user), do: answer
  defp held(AccessPermissions, opts, user), do: AccessPermissions.match?(user, %{}, opts)
  defp held(Check.ActorPresent, _opts, user), do: not is_nil(user)

  # A master's actor in a site is the master acting there (`AdminSite.acting/2`), whose fields
  # differ from the user's own: only a site user's fields are known.
  defp held(Check.ActorAttributeEquals, _opts, %{site_id: nil}), do: :unknown

  defp held(Check.ActorAttributeEquals, opts, %{} = user),
    do: Map.get(user, opts[:attribute]) == opts[:value]

  defp held(_module, _opts, _user), do: :unknown

  defp known(Check.Static, opts, _action), do: opts[:result] == true
  defp known(Check.Action, opts, action), do: action.name in List.wrap(opts[:action])
  defp known(Check.ActionType, opts, action), do: action.type in List.wrap(opts[:type])
  defp known(module, _opts, _action) when module in @never, do: false
  defp known(_module, _opts, _action), do: :unknown
end
