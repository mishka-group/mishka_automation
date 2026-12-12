# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LevelAnswered do
  @moduledoc """
  What answering a level card does (#37), in the answer's own transaction, as the person who
  answered:

    * approved: the workflow goes up one level until the request's expiry date, or three months
      ahead when the move does not ask for one (`MishkaAutomation.Workflow.Trust.raise_until/2`;
      `MishkaAutomation.Workflow :raise_level`, its master twin for a master), with the evidence
      on record kept in the ledger, and the end of the raise that ran before it
      (`evidence["until_before"]`), which taking the raise back gives back
      (`MishkaAutomation.Resources.Changes.UndoLevelAnswer`). With a line the move needs not on
      record (`MishkaAutomation.Workflow.Trust.required_lines/2`, the site's checks for the level
      it asks for) the answer is refused: a promotion without evidence is refused, unless a
      master or the site's owner gives why (`anyway`, `MishkaAutomation.Workflow.Trust.raise_check/3`),
      which the ledger keeps;
    * rejected: the ledger keeps the refusal with its reason (`:level_changed`, kind `refused`),
      and the workflow stays where it is.

  Either way the person who asked hears it in the bell, with the reason of a refusal
  (`MishkaAutomation.Trust.AnswerNotice`).

  Asking for changes or answering it as a question is refused. A card of a run is left alone.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Signals
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Trust.AnswerNotice
  alias MishkaAutomation.Workflow.Trust

  @impl true
  def change(%{data: %{purpose: :level}} = changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, wait ->
      decide(changeset, wait, context.actor)
    end)
  end

  def change(changeset, _opts, _context), do: changeset

  defp decide(changeset, %{answer_kind: kind} = wait, actor)
       when kind in [:approved, :rejected] do
    decision = wait.decision || %{}

    with {:ok, workflow} <- workflow(wait) do
      rule = Trust.rule(workflow.site_id)
      snapshot = Trust.snapshot(workflow.evidence, decision["evidence"], rule)
      done(kind, changeset, wait, workflow, decision, {snapshot, rule}, actor)
    end
  end

  defp decide(_changeset, _wait, _actor),
    do: Helpers.refuse_answer(gettext("A request to go up is approved or refused."))

  defp done(:approved, changeset, wait, workflow, decision, {snapshot, rule}, actor) do
    to_level = decision["to"] || workflow.level + 1
    missing = Trust.missing(workflow.evidence, decision["evidence"], rule, to_level)
    anyway = Ash.Changeset.get_argument(changeset, :anyway)

    case Trust.raise_check(missing, anyway, actor) do
      {:error, message} ->
        Helpers.refuse_answer(message)

      _goes_ahead ->
        params = %{
          level: to_level,
          until: Trust.raise_until(decision["evidence"]),
          reason: decision["prompt"],
          evidence: Map.put(snapshot, "until_before", until_text(workflow.level_until)),
          request_id: wait.id,
          anyway: anyway
        }

        with {:ok, _raised} <- Scope.update(workflow, :raise_level, params, actor) do
          AnswerNotice.tell(wait, workflow, :approved, actor)
          {:ok, wait}
        end
    end
  end

  defp done(:rejected, changeset, wait, workflow, decision, {snapshot, _rule}, actor) do
    fields = %{
      workflow_id: workflow.id,
      workflow_name: workflow.name,
      level: decision["to"] || workflow.level + 1,
      from: workflow.level,
      reason: (wait.answer || %{})["note"],
      by_id: actor && actor.id,
      kind: :refused,
      evidence: snapshot
    }

    with :ok <- Ash.Signals.emit(changeset, Signals, :level_changed, fields) do
      AnswerNotice.tell(wait, workflow, :rejected, actor)
      {:ok, wait}
    end
  end

  defp until_text(nil), do: nil
  defp until_text(until), do: DateTime.to_iso8601(until)

  defp workflow(wait) do
    Ash.get(MishkaAutomation.Workflow, wait.workflow_id,
      action: :read_any,
      tenant: wait.site_id,
      authorize?: false,
      load: [:evidence]
    )
  end
end
