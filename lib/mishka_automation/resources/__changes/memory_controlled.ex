# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MemoryControlled do
  @moduledoc """
  The press of a workflow's memory control (`:control_memory`, #142): after the workflow is
  saved, one `MishkaAutomation.MemoryAction` row for each thing it changed (its state, its cap),
  and with `cancel: true` its runs in flight stopped on every node
  (`MishkaAutomation.Memory.Control.cancel/1`) and a row with how many stopped on this node. The
  rows are written in the same transaction as the workflow; the cancel after it commits.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Memory.Control

  @impl true
  def change(changeset, _opts, context) do
    by_id = context.actor && Map.get(context.actor, :id)
    reason = Changeset.get_argument(changeset, :reason)
    before = changeset.data

    changeset
    |> Changeset.after_action(fn _changeset, workflow ->
      Enum.each(changed(before, workflow), &kept(&1, workflow, by_id, reason))
      {:ok, workflow}
    end)
    |> Changeset.after_transaction(fn changeset, result ->
      cancelled(Changeset.get_argument(changeset, :cancel), result, by_id, reason)
    end)
  end

  defp changed(before, workflow) do
    state =
      if before.memory_state != workflow.memory_state,
        do: [{workflow.memory_state, before.memory_state, workflow.memory_state}],
        else: []

    cap =
      if before.memory_at_once != workflow.memory_at_once,
        do: [{:cap, before.memory_at_once, workflow.memory_at_once}],
        else: []

    state ++ cap
  end

  defp kept({kind, from, to}, workflow, by_id, reason, count \\ nil) do
    MishkaAutomation.MemoryAction
    |> Changeset.for_create(
      :record,
      %{
        scope: :workflow,
        workflow_id: workflow.id,
        kind: kind,
        from: text(from),
        to: text(to),
        count: count,
        reason: reason,
        by_id: by_id
      },
      tenant: workflow.site_id,
      authorize?: false
    )
    |> Ash.create!(authorize?: false)
  end

  defp cancelled(true, {:ok, workflow}, by_id, reason) do
    count = Control.cancel({:workflow, workflow.id})
    kept({:cancelled, nil, nil}, workflow, by_id, reason, count)
    {:ok, workflow}
  end

  defp cancelled(_cancel, result, _by_id, _reason), do: result

  defp text(nil), do: nil
  defp text(value), do: to_string(value)
end
