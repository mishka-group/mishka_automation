# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.UndoLevelAnswer do
  @moduledoc """
  Takes back the answer of a request to go up (`MishkaAutomation.Wait :undo_level_answer`), in one
  transaction, as the person who answered it:

    * the card is open again, as it was before the answer, with its evidence on record;
    * a raise goes back down one level, with the end of the raise that ran before it
      (`MishkaAutomation.Workflow.RaiseBack`, which writes the ledger's `undone` line);
    * a refusal leaves the level as it is and writes the ledger's `undone` line
      (`:level_changed`).

  Each `undone` line names the entry it takes back (`evidence["undoes"]`), so the gate measures
  its evidence as if the answer had never been given (`MishkaAutomation.Workflow`'s `evidence`).

  Refused when someone else answered it, when it was taken back already (of two Undos the database
  takes the first), when more than
  `MishkaAutomation.Workflow.Trust.undo_seconds/0` went by, when the workflow's level changed
  since the raise, or when a new request of the workflow is open.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidArgument
  alias MishkaAutomation.Engine.Signals
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.{RaiseBack, Trust}

  @reopened %{
    state: :open,
    answer: nil,
    answered_at: nil,
    answered_by_id: nil,
    answer_kind: nil,
    reason_kind: nil,
    answered_where: nil,
    answered_in: nil,
    waited_seconds: nil,
    then_text: nil
  }

  @doc """
  The fields an answered card takes when its answer is taken back: open again, with nothing of
  the answer left (also a share card's `:reopen_share`).
  """
  @spec reopened() :: map()
  def reopened, do: @reopened

  @impl true
  def change(changeset, _opts, %{actor: %{id: _id} = actor}) do
    case refusal(changeset.data, actor, DateTime.utc_now()) do
      nil ->
        answered = changeset.data

        changeset
        |> Changeset.force_change_attributes(@reopened)
        |> Changeset.filter(expr(state == :answered))
        |> Changeset.after_action(fn changeset, wait ->
          undo(changeset, answered, wait, actor)
        end)
        |> Helpers.told_late(&late/0)

      message ->
        Changeset.add_error(changeset, field: :answer, message: message)
    end
  end

  def change(changeset, _opts, _context),
    do: Changeset.add_error(changeset, field: :answer, message: only_answerer())

  defp refusal(%{answered_by_id: id}, %{id: actor_id}, _now) when id != actor_id,
    do: only_answerer()

  defp refusal(%{answer_kind: kind}, _actor, _now) when kind not in [:approved, :rejected],
    do: gettext("Only a raise or a refusal can be taken back.")

  defp refusal(%{answered_at: %DateTime{} = at}, _actor, now) do
    case DateTime.diff(now, at, :second) > Trust.undo_seconds() do
      true -> gettext("It is too late to take this back.")
      false -> nil
    end
  end

  defp refusal(_wait, _actor, _now), do: gettext("It is too late to take this back.")

  defp late,
    do:
      InvalidArgument.exception(
        field: :answer,
        message: gettext("The answer was taken back already.")
      )

  defp only_answerer, do: gettext("Only the person who answered it can take the answer back.")

  defp undo(changeset, answered, wait, actor) do
    with {:ok, workflow} <- workflow(wait),
         nil <- open_other(workflow, wait),
         entry = RaiseBack.entry(workflow, written(answered.answer_kind), actor),
         :ok <- back(answered.answer_kind, changeset, answered, workflow, entry, actor) do
      {:ok, wait}
    else
      message when is_binary(message) -> Helpers.refuse_answer(message)
      {:error, error} -> {:error, error}
    end
  end

  # The kind of ledger entry the answer wrote.
  defp written(:approved), do: :raised
  defp written(:rejected), do: :refused

  defp open_other(%{open_request_id: id}, %{id: wait_id}) when id in [nil, wait_id], do: nil
  defp open_other(_workflow, _wait), do: gettext("A new request to go up is open already.")

  defp back(:approved, _changeset, answered, workflow, entry, actor) do
    case workflow.level == (answered.decision || %{})["to"] do
      true ->
        with {:ok, _back} <- RaiseBack.take_back(workflow, entry, actor), do: :ok

      false ->
        RaiseBack.changed_text()
    end
  end

  defp back(:rejected, changeset, _answered, workflow, entry, actor) do
    fields = %{
      workflow_id: workflow.id,
      workflow_name: workflow.name,
      level: workflow.level,
      from: workflow.level,
      by_id: actor.id,
      kind: :undone,
      evidence: RaiseBack.undoes(entry)
    }

    Ash.Signals.emit(changeset, Signals, :level_changed, fields)
  end

  defp workflow(wait) do
    Ash.get(Workflow, wait.workflow_id,
      action: :read_any,
      tenant: wait.site_id,
      authorize?: false,
      load: [:open_request_id]
    )
  end
end
