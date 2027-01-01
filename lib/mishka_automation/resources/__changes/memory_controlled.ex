# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MemoryControlled do
  @moduledoc """
  The press of a workflow's memory control (`:control_memory`, #142): after the workflow is
  saved, one `MishkaAutomation.MemoryAction` row for each thing it changed (its state, its cap,
  its memory limits), and with `cancel: true` its runs in flight stopped on every node
  (`MishkaAutomation.Memory.Control.cancel/1`) and a row with how many stopped on this node. The
  rows are written in the same transaction as the workflow; the cancel after it commits.

  `limits` (#163) are its own memory limits, `on_full`, `keep_failures`, `keep_failure_input`
  and `sample_every`, checked by `MishkaAutomation.Workflow.Definition.Limits.Memory` and put in
  its newest draft's `limits.memory` (`MishkaAutomation.Resources.Changes.Draft.put_newest/3`), so they hold from its next publish. The draft's stamp
  (`draft_revision`) does not move, so an open builder's next save is not refused; that save
  keeps them (`MishkaAutomation.Resources.Changes.SaveDraft`). Their row's `from` and `to` are
  `limits_text/1`.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Memory.Control
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.Definition.Limits.Memory, as: MemoryLimits

  @limits [:on_full, :keep_failures, :keep_failure_input, :sample_every]

  @impl true
  def change(changeset, _opts, context) do
    by_id = context.actor && Map.get(context.actor, :id)
    reason = Changeset.get_argument(changeset, :reason)
    before = changeset.data

    changeset
    |> put_limits(Changeset.get_argument(changeset, :limits))
    |> Changeset.after_action(fn _changeset, workflow ->
      Enum.each(changed(before, workflow), &kept(&1, workflow, by_id, reason))
      {:ok, workflow}
    end)
    |> Changeset.after_transaction(fn changeset, result ->
      cancelled(Changeset.get_argument(changeset, :cancel), result, by_id, reason)
    end)
  end

  defp put_limits(changeset, nil), do: changeset

  defp put_limits(changeset, %{} = limits) do
    given =
      @limits |> Map.new(&{&1, given(limits, &1)}) |> Map.reject(fn {_k, v} -> is_nil(v) end)

    Draft.put_newest(
      changeset,
      &with_limits(&1.draft, given),
      &Changeset.force_change_attribute(&1, :draft, &2)
    )
  end

  defp with_limits(draft, given) do
    case draft |> memory() |> Map.merge(given) |> MemoryLimits.builder() do
      {:ok, built} ->
        memory = built |> Map.from_struct() |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)
        Draft.in_block(draft, "limits", "memory", memory)

      {:error, errors} ->
        {:error, :limits,
         errors |> List.wrap() |> Enum.map_join(" ", &(&1[:message] || "is not valid"))}
    end
  end

  defp given(limits, key), do: Map.get(limits, key, Map.get(limits, Atom.to_string(key)))

  # The draft's memory limits, atom keys, every one filled with its default.
  defp memory(draft) do
    stored = get_in(draft, ["limits", "memory"]) || %{}

    Map.new(@limits ++ [:step_events], &{&1, given(stored, &1)})
    |> Map.reject(&is_nil(elem(&1, 1)))
  end

  @doc """
  The four memory limits of `draft` as one short text, what a `MishkaAutomation.MemoryAction`
  row keeps in `from` and `to`: `on_full,keep_failures,sample_every,input` (or `no_input`), each
  missing one its default, for example `"spill,50,1000,input"`.
  """
  @spec limits_text(map() | nil) :: String.t()
  def limits_text(draft) do
    {:ok, built} = draft |> Kernel.||(%{}) |> memory() |> MemoryLimits.builder()
    input = if built.keep_failure_input, do: "input", else: "no_input"
    Enum.join([built.on_full, built.keep_failures, built.sample_every, input], ",")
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

    limits =
      if limits_text(before.draft) != limits_text(workflow.draft),
        do: [{:limits, limits_text(before.draft), limits_text(workflow.draft)}],
        else: []

    state ++ cap ++ limits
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
