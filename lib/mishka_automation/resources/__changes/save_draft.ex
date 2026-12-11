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

  A saved draft never changes the workflow's memory limits (`limits.memory`, #163) either: it keeps
  the ones the workflow holds, which only its "How it runs" form changes
  (`MishkaAutomation.Resources.Changes.MemoryControlled`), so an open builder never puts back
  older ones.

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
    changeset
    |> put(Changeset.get_argument(changeset, :draft))
    |> keep_level(changeset.data.level)
    |> keep_memory(changeset.data.draft)
  end

  # The builder never sets a workflow's memory limits: "How it runs" does
  # (`MishkaAutomation.Resources.Changes.MemoryControlled`), so a save keeps the ones it holds.
  defp keep_memory(changeset, held) do
    draft = Changeset.get_attribute(changeset, :draft)
    kept = held_memory(held)

    case held_memory(draft) do
      ^kept -> changeset
      _other -> Changeset.force_change_attribute(changeset, :draft, memory_put(draft, kept))
    end
  end

  defp memory_put(draft, nil), do: Map.update!(draft, "limits", &Map.delete(&1, "memory"))

  defp memory_put(draft, kept),
    do: Map.put(draft, "limits", Map.put(Map.get(draft, "limits") || %{}, "memory", kept))

  defp held_memory(%{"limits" => %{"memory" => %{} = memory}}), do: memory
  defp held_memory(_held), do: nil

  defp keep_level(changeset, level) when is_integer(level) do
    draft =
      changeset
      |> Changeset.get_attribute(:draft)
      |> put_in([Access.key("limits", %{}), "level"], level)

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
