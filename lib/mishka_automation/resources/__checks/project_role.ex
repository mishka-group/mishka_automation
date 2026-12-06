# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.ProjectRole do
  @moduledoc """
  The one rule of who may do what with a thing of a project: the actor holds at least `:role` in
  that project. A role includes the ones before it: `viewer` < `runner` < `editor` < `publisher`.

      authorize_if {ProjectRole, role: :editor}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}

  `:through` is the path from the resource to the thing that belongs to the project: none for a
  `MishkaAutomation.Workflow`, `[:workflow]` for a `MishkaAutomation.Version` or a
  `MishkaAutomation.Run`, `[:run, :workflow]` for a `MishkaAutomation.StepRun` or a
  `MishkaAutomation.Wait`, `[:from_workflow]` for a `MishkaAutomation.SavedTemplate`. It is a filter
  check, so a list, a count and a search show only what the actor may see; on a create it is
  checked against the new row inside the action's transaction.

  A master and a person holding all of Automation (`admin:dashboard:automation:*` or its API twin,
  as a site's owner does) hold every role; policies say so beside this check.
  """

  use Ash.Policy.FilterCheck

  @roles [:viewer, :runner, :editor, :publisher]

  @doc "Every role, lowest first."
  @spec roles() :: [atom()]
  def roles, do: @roles

  @doc "The roles that include `role`: it and every one after it."
  @spec at_least(atom()) :: [atom()]
  def at_least(role), do: Enum.drop_while(@roles, &(&1 != role))

  @impl true
  def describe(opts), do: "actor holds at least #{opts[:role]} in the project"

  @impl true
  def filter(_actor, _authorizer, opts), do: member(opts[:through] || [], at_least(opts[:role]))

  defp member([], roles),
    do: expr(exists(project.members, user_id == ^actor(:id) and role in ^roles))

  defp member([:workflow], roles),
    do: expr(exists(workflow.project.members, user_id == ^actor(:id) and role in ^roles))

  defp member([:from_workflow], roles),
    do: expr(exists(from_workflow.project.members, user_id == ^actor(:id) and role in ^roles))

  defp member([:run, :workflow], roles),
    do: expr(exists(run.workflow.project.members, user_id == ^actor(:id) and role in ^roles))
end
