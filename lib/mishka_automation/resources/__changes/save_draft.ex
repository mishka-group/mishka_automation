# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SaveDraft do
  @moduledoc """
  Keeps the Builder's draft as it is, with what is still wrong with it.

  The workflow's own run limit is kept on the workflow (`max_run_seconds`), where its Settings tab
  reads it too: a draft that carries `limits.max_run_seconds` (the builder sets it beside the
  trigger, empty for the site's) sets it there and is kept without it, so the two never differ.
  A draft without the key leaves the limit as it is. Its run mode (`limits.run_mode`, ADR 0017)
  is moved to the workflow's `run_mode` the same way: `"memory"` or `"durable"`. A workflow's first draft
  (`MishkaAutomation.Resources.Changes.StartDraft`) is put the same way, with `put/2`.

  A workflow's memory limits (`limits.memory`, #163) are also written by its "How it runs" form
  (`MishkaAutomation.Resources.Changes.MemoryControlled`) without moving `draft_revision`, so a
  builder save says which ones its session read with `memory_mark` (`memory_mark/1`, in the
  builder's draft stamp): when the draft still holds those, the session left them alone and the
  workflow keeps the ones it holds now; when it holds others, the person changed them in the Code
  view and theirs are saved, unless the workflow's changed since the session read them, which is
  refused as a stale save (`Ash.Error.Changes.StaleRecord`). A save with no `memory_mark` writes
  the draft as given.

  A saved draft never changes the workflow's level: its `limits.level` is kept at the level the
  workflow holds, which only its own recorded actions change (`:raise_level`, `:lower_level` and
  the drop when a raise ends), each written to the ledger (`MishkaAutomation.LevelChange`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @lifted [:max_run_seconds, :run_mode]

  @impl true
  def change(changeset, _opts, _context) do
    save(changeset, Changeset.get_argument(changeset, :draft))
  end

  # The action itself refuses a save without its draft.
  defp save(changeset, nil), do: changeset

  defp save(changeset, draft) do
    changeset
    |> Draft.refuse_kinds(draft, changeset.data.draft)
    |> put(draft)
    |> keep_level(changeset.data.level)
    |> keep_memory(changeset.data.draft)
  end

  # The memory limits the save writes: see the moduledoc.
  defp keep_memory(changeset, held) do
    draft = Changeset.get_attribute(changeset, :draft)
    stored = held_memory(held)
    given = held_memory(draft)

    case {Changeset.get_argument(changeset, :memory_mark), memory_mark(draft)} do
      {nil, _given} -> changeset
      {mark, mark} -> keep_stored(changeset, draft, stored, given)
      {mark, _changed} -> edited(changeset, mark, stored)
    end
  end

  defp keep_stored(changeset, _draft, stored, stored), do: changeset

  defp keep_stored(changeset, draft, stored, _given),
    do: Changeset.force_change_attribute(changeset, :draft, memory_put(draft, stored))

  defp edited(changeset, mark, stored) do
    case memory_mark(%{"limits" => %{"memory" => stored}}) do
      ^mark ->
        changeset

      _newer ->
        Changeset.add_error(
          changeset,
          Ash.Error.Changes.StaleRecord.exception(
            resource: changeset.resource,
            filter: %{memory_mark: mark}
          )
        )
    end
  end

  @doc """
  The mark of `draft`'s memory limits (`limits.memory`), which the builder's draft stamp carries
  (`MishkaAutomationWeb.Builder.Document`), so a save can tell whether the session changed them.
  """
  @spec memory_mark(map() | nil) :: non_neg_integer()
  def memory_mark(draft), do: :erlang.phash2(held_memory(draft))

  defp memory_put(%{"limits" => %{}} = draft, nil),
    do: Map.update!(draft, "limits", &Map.delete(&1, "memory"))

  defp memory_put(draft, kept), do: Draft.in_block(draft, "limits", "memory", kept)

  defp held_memory(%{"limits" => %{"memory" => %{} = memory}}), do: memory
  defp held_memory(_held), do: nil

  defp keep_level(changeset, level) when is_integer(level) do
    draft =
      changeset |> Changeset.get_attribute(:draft) |> Draft.in_block("limits", "level", level)

    Changeset.force_change_attributes(changeset, %{draft: draft, level: level})
  end

  defp keep_level(changeset, _level), do: changeset

  @doc """
  Puts `draft` on the workflow changeset, its run limit and its run mode on the workflow (see the
  moduledoc).
  """
  @spec put(Changeset.t(), map()) :: Changeset.t()
  def put(changeset, draft) do
    {lifted, kept} = lift(draft)

    changeset
    |> Changeset.force_change_attributes(lifted)
    |> Draft.put(kept)
  end

  defp lift(%{} = draft) do
    case Enum.find(draft, &(elem(&1, 0) in ["limits", :limits])) do
      {key, %{} = limits} ->
        {lifted, limits} = Enum.reduce(@lifted, {%{}, limits}, &lifted/2)
        {lifted, Map.put(draft, key, limits)}

      _none ->
        {%{}, draft}
    end
  end

  defp lift(draft), do: {%{}, draft}

  defp lifted(attribute, {lifted, limits}) do
    case Enum.find(limits, &(elem(&1, 0) in [attribute, Atom.to_string(attribute)])) do
      {name, value} ->
        {Map.put(lifted, attribute, cast(attribute, value)), Map.delete(limits, name)}

      nil ->
        {lifted, limits}
    end
  end

  defp cast(:run_mode, mode) when mode in ["memory", :memory], do: :memory
  defp cast(:run_mode, _mode), do: :durable
  defp cast(_attribute, value), do: value
end
