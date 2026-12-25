# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WaitReason.Workflow do
  @moduledoc """
  The core's wait reason `workflow`: the workflow a "Run another workflow" step runs starts nothing now.
  It is archived, paused, was never published, or is not on the site any more
  (`MishkaAutomation.Workflow.Called`). Its name is that workflow's id.

  What waits goes on when it is published or turned on
  (`MishkaAutomation.Resources.Changes.CallersGoOn`). A workflow that runs itself needs nothing.
  `said/2` names who archived or paused it and why, from its own row: one query for the people.
  """

  use MishkaAutomation.WaitReason,
    key: "workflow",
    label: "Another workflow does not run",
    summary: "The workflow a step runs is archived, paused, never published, or gone."

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{People, Scope}
  alias MishkaAutomation.Workflow.Called
  alias MishkaAutomationWeb.Routes

  @impl MishkaAutomation.WaitReason
  def needs(step), do: List.wrap(Called.of_step(step)) -- [step["workflow_id"]]

  @impl MishkaAutomation.WaitReason
  def missing(names, site_id),
    do: names |> Enum.filter(&match?({:ok, _id}, Ecto.UUID.cast(&1))) |> Called.stopped(site_id)

  @impl MishkaAutomation.WaitReason
  def short(_id, :gone), do: gettext("a workflow it runs is not on this site")
  def short(_id, %{state: state, name: name}), do: plain("default", text(state), name: name)

  defp text(:archived), do: gettext_noop(~s(the workflow "{$name}" is archived))
  defp text(:paused), do: gettext_noop(~s(the workflow "{$name}" is paused))
  defp text(_draft), do: gettext_noop(~s(the workflow "{$name}" was never published))

  @impl MishkaAutomation.WaitReason
  def said(held, %{site_id: site_id, viewer: viewer}) do
    people =
      held |> Enum.map(fn {_id, called} -> made(called)[:by_id] end) |> People.by_id(viewer)

    for {id, called} <- held do
      made = made(called)
      may? = may?(called, viewer, site_id)

      %{
        what: short(id, called),
        since: made[:at],
        by: get_in(people, [made[:by_id], :name]),
        why: made[:why],
        next: next(called),
        may: may?,
        who: if(not may?, do: who(called)),
        link: if(called != :gone, do: Routes.workflow_path(id)),
        open: gettext("Open that workflow")
      }
    end
  end

  defp made(%{state: :archived} = called),
    do: %{at: called.archived_at, by_id: called.archived_by_id, why: called.archived_reason}

  defp made(%{state: :paused} = called),
    do: %{at: called.paused_at, by_id: called.paused_by_id, why: called.paused_reason}

  defp made(_draft_or_gone), do: %{}

  defp may?(:gone, _viewer, _site_id), do: false

  defp may?(%{state: state} = called, viewer, site_id),
    do: Scope.may?(called, back(state), viewer, site_id)

  defp back(:archived), do: :unarchive
  defp back(:paused), do: :resume
  defp back(_draft), do: :publish

  defp next(%{state: :archived}),
    do:
      gettext(
        "What waits goes on when it is restored and turned on. Or publish the workflow with another one in that step, for new starts."
      )

  defp next(%{state: :paused}), do: gettext("What waits goes on when it is turned on again.")

  defp next(:gone),
    do: gettext("Publish the workflow with another one in that step, for new starts.")

  defp next(_draft), do: gettext("What waits goes on when it is published.")

  defp who(:gone), do: gettext("Someone who may edit the workflow can pick another one.")
  defp who(_called), do: gettext("Someone who may publish in its project can bring it back.")
end
