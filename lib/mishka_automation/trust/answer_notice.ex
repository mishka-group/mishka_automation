# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.AnswerNotice do
  @moduledoc """
  What the person who asked a workflow to go up hears when the request is answered, through the
  core's notifications (`MishkaCmsCore.Notify`, the bell), as Automation's other notices:
  `automation:level:answered`, to the request's `asked_by_id`, with the workflow's name and the
  move, and for a refusal the reason the person who refused wrote; an approval is a `:success`
  notice (green in the bell), a refusal an `:error` one (red). It links to the workflow's
  Trust tab, where the ledger keeps the answer.

  Sent by `MishkaAutomation.Resources.Changes.LevelAnswered` in the answer's own transaction, so
  an answer that is refused tells nobody. Nobody hears of their own answer, and a request with no
  asker on record tells nobody. Taking the answer back a moment after (Undo) does not take the
  notice back; the ledger says it was undone.

  It is a switch on the CMS's Settings page, for the site and for each person
  (`MishkaAutomation.Hooks.NoticeSettings`).

  ## Telemetry

  `[:mishka_cms, :automation_level, :asker_told]` (`told_event/0`) after the notice was handed to
  the core, with the measurement `:count` (`1`) and the metadata `:site_id`, `:workflow_id`,
  `:wait_id` and `:kind` (`:approved` or `:rejected`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaCmsCore.Notify

  @type_key "automation:level:answered"
  @told [:mishka_cms, :automation_level, :asker_told]

  @doc "The notice's type: `\"automation:level:answered\"`."
  @spec type() :: String.t()
  def type, do: @type_key

  @doc "Attach to it to hear an asker told (see the moduledoc)."
  @spec told_event() :: [atom()]
  def told_event, do: @told

  @doc """
  Tells the asker of the level card `wait` that `actor` answered it as `kind` (`:approved` or
  `:rejected`) for `workflow`.
  """
  @spec tell(map(), map(), :approved | :rejected, map() | nil) :: :ok
  def tell(wait, workflow, kind, actor) do
    decision = wait.decision || %{}
    asker = decision["asked_by_id"]

    case is_binary(asker) and asker != (actor && actor.id) do
      true -> deliver(wait, workflow, kind, decision, asker)
      false -> :ok
    end
  end

  defp deliver(wait, workflow, kind, decision, asker) do
    {title, severity, icon} = looks(kind)

    Notify.deliver(
      %{
        type: @type_key,
        title: title,
        body: body(kind, workflow, decision, wait.answer || %{}),
        icon: icon,
        severity: severity,
        link: MishkaAutomationWeb.Routes.workflow_path(workflow.id, "trust"),
        source: "mishka_automation",
        metadata: %{"wait_id" => wait.id, "workflow_id" => workflow.id, "kind" => to_string(kind)}
      },
      user: asker,
      site_id: wait.site_id
    )

    :telemetry.execute(@told, %{count: 1}, %{
      site_id: wait.site_id,
      workflow_id: workflow.id,
      wait_id: wait.id,
      kind: kind
    })
  end

  defp looks(:approved),
    do: {gettext_noop("Your request to go up was approved"), :success, "hero-arrow-trending-up"}

  defp looks(:rejected),
    do: {gettext_noop("Your request to go up was refused"), :error, "hero-shield-exclamation"}

  defp body(:approved, workflow, decision, _answer),
    do:
      plain("default", gettext_noop("\"{$workflow}\" now runs at level {$to}."),
        workflow: workflow.name,
        to: decision["to"] || workflow.level + 1
      )

  defp body(:rejected, workflow, _decision, answer) do
    stays =
      plain("default", gettext_noop("\"{$workflow}\" stays at level {$level}."),
        workflow: workflow.name,
        level: workflow.level
      )

    case answer["note"] do
      note when is_binary(note) and note != "" ->
        stays <> " " <> plain("default", gettext_noop("Why: {$note}"), note: note)

      _none ->
        stays
    end
  end
end
