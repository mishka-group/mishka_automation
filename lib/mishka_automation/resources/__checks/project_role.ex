# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.ProjectRole do
  @moduledoc """
  The one rule of who may do what with a thing of a project: the actor's role in that project
  holds, on the actor's site, the ability `:role` stands for (`see` for `:viewer`, `run` for
  `:runner`, `edit` for `:editor`, `publish` for `:publisher`), as the site's "Who may use it"
  table says (`MishkaAutomation.Settings.Roles`). As the roles ship, a role includes the ones
  before it: `viewer` < `runner` < `editor` < `publisher`; a site that takes `run` from its
  runners keeps them out of every start, at once.

      authorize_if {ProjectRole, role: :editor}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}

  `:through` is the path from the resource to the thing that belongs to the project: none for a
  `MishkaAutomation.Workflow`, `[:workflow]` for a `MishkaAutomation.Version` or a
  `MishkaAutomation.Run`, `[:run, :workflow]` for a `MishkaAutomation.StepRun` or a
  `MishkaAutomation.Wait`, `[:from_workflow]` for a `MishkaAutomation.SavedTemplate`. It is a filter
  check, so a list, a count and a search show only what the actor may see; on a create it is
  checked against the new row inside the action's transaction. Reading the table costs no query
  (the core's settings are in memory).

  A master and a person holding all of Automation (`admin:dashboard:automation:*` or its API twin,
  as a site's owner does) hold every role; policies say so beside this check.
  """

  use Ash.Policy.FilterCheck

  alias MishkaAutomation.Settings.Roles

  @roles [:viewer, :runner, :editor, :publisher]

  @doc "Every role, lowest first."
  @spec roles() :: [atom()]
  def roles, do: @roles

  @doc "The roles that include `role` as the roles ship: it and every one after it."
  @spec at_least(atom()) :: [atom()]
  def at_least(role), do: Enum.drop_while(@roles, &(&1 != role))

  @doc """
  The roles that hold, on `site_id`, the ability `role` stands for
  (`MishkaAutomation.Settings.Roles.role_ability/1`): who passes `{ProjectRole, role: role}`.
  """
  @spec at_least(atom(), String.t() | nil) :: [atom()]
  def at_least(role, site_id), do: role |> Roles.role_ability() |> Roles.holding(site_id)

  @doc """
  The roles whose members answer a decision card that asks for `role` (`role:<role>`) on
  `site_id`: at least `role`, and holding `answer` there.
  """
  @spec answering(atom(), String.t() | nil) :: [atom()]
  def answering(role, site_id) do
    answer = Roles.holding("answer", site_id)
    Enum.filter(at_least(role), &(&1 in answer))
  end

  @impl true
  def describe(opts), do: "actor's role in the project may do what #{opts[:role]} does"

  @impl true
  def filter(actor, _authorizer, opts),
    do: member(opts[:through] || [], at_least(opts[:role], site(actor)))

  defp site(%{site_id: site_id}), do: site_id
  defp site(_actor), do: nil

  defp member([], roles),
    do: expr(exists(project.members, user_id == ^actor(:id) and role in ^roles))

  defp member([:workflow], roles),
    do: expr(exists(workflow.project.members, user_id == ^actor(:id) and role in ^roles))

  defp member([:from_workflow], roles),
    do: expr(exists(from_workflow.project.members, user_id == ^actor(:id) and role in ^roles))

  defp member([:run, :workflow], roles),
    do: expr(exists(run.workflow.project.members, user_id == ^actor(:id) and role in ^roles))
end
