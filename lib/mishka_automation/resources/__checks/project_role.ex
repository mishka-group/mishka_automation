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
  `MishkaAutomation.Workflow` or a `MishkaAutomation.CodingTask`, `[:workflow]` for a
  `MishkaAutomation.Version` or a `MishkaAutomation.Run`, `[:run, :workflow]` for a `MishkaAutomation.StepRun` or a
  `MishkaAutomation.Wait`, `[:from_workflow]` for a `MishkaAutomation.SavedTemplate`,
  `[:suite, :workflow]` for an example or a run of a workflow's eval suite and
  `[:run, :suite, :workflow]` for a result of one, and `[:shadow, :workflow]` for an answer of a prompt
  in shadow. It is a filter
  check, so a list, a count and a search show only what the actor may see; on a create it is
  checked against the new row inside the action's transaction. Reading the table costs no query
  (the core's settings are in memory).

  A line of the log with no run (`MishkaAutomation.RunEvent`) is read by the members of the project it is
  about, itself or through its workflow.

  The workflow a bot runs as (`bot_id`) is no project's to share: no role reaches it, its runs or their
  records (`MishkaAutomation.Resources.Fragments.WorkflowBot`).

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

  @doc """
  The same rule as an expression on a `MishkaAutomation.ProjectMember` row: its role answers a
  card asking for `level` on its own site. `{:site, site_id}` asks one site's table; `:all` asks
  every site's at once (`MishkaAutomation.Settings.Roles.answer_sets/0`): one clause for the sites
  that keep the default table, and one for each group of sites sharing an override of their own.
  No query: the tables are read from memory.
  """
  @spec answering_expr(atom(), {:site, String.t() | nil} | :all) :: Ash.Expr.t()
  def answering_expr(level, {:site, site_id}), do: expr(role in ^answering(level, site_id))

  def answering_expr(level, :all) do
    %{default: default, sites: sites} = Roles.answer_sets()
    overridden = Map.keys(sites)

    sites
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.reduce(
      expr(role in ^within(level, default) and site_id not in ^overridden),
      fn {answer, ids}, all ->
        expr(^all or (role in ^within(level, answer) and site_id in ^ids))
      end
    )
  end

  defp within(level, answer), do: Enum.filter(at_least(level), &(&1 in answer))

  @impl true
  def describe(opts), do: "actor's role in the project may do what #{opts[:role]} does"

  @impl true
  def filter(nil, _authorizer, _opts), do: expr(false)

  # A line of the log may belong to no run: then to the workflow or the project it is about.
  def filter(actor, %{resource: MishkaAutomation.RunEvent}, opts) do
    roles = at_least(opts[:role], site(actor))
    of_run = member([:run, :workflow], roles)

    expr(
      ^of_run or
        exists(about_workflow, is_nil(bot_id) and exists(project.members, ^held(roles))) or
        exists(about_project.members, ^held(roles))
    )
  end

  def filter(actor, %{resource: resource}, opts),
    do: member(opts[:through] || resource, at_least(opts[:role], site(actor)))

  defp site(%{site_id: site_id}), do: site_id
  defp site(_actor), do: nil

  # No role in a project reaches the workflow a bot runs as, nor what belongs to it.
  defp member(MishkaAutomation.Workflow, roles),
    do: expr(is_nil(bot_id) and exists(project.members, ^held(roles)))

  defp member([:workflow], roles),
    do: expr(exists(workflow, is_nil(bot_id) and exists(project.members, ^held(roles))))

  defp member([:from_workflow], roles),
    do: expr(exists(from_workflow, is_nil(bot_id) and exists(project.members, ^held(roles))))

  defp member([:run, :workflow], roles),
    do: expr(exists(run.workflow, is_nil(bot_id) and exists(project.members, ^held(roles))))

  defp member([:suite, :workflow], roles),
    do: expr(exists(suite.workflow, is_nil(bot_id) and exists(project.members, ^held(roles))))

  defp member([:run, :suite, :workflow], roles),
    do: expr(exists(run.suite.workflow, is_nil(bot_id) and exists(project.members, ^held(roles))))

  defp member([:shadow, :workflow], roles),
    do: expr(exists(shadow.workflow, is_nil(bot_id) and exists(project.members, ^held(roles))))

  # A row of the project itself: a member, a saved template, a coding task.
  defp member(resource, roles) when is_atom(resource),
    do: expr(exists(project.members, ^held(roles)))

  defp held(roles), do: expr(user_id == ^actor(:id) and role in ^roles)
end
