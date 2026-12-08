# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SaveDraft do
  @moduledoc """
  Keeps the Builder's draft as it is, with what is still wrong with it.

  The workflow's own run limit is kept on the workflow (`max_run_seconds`), where its Settings tab
  reads it too: a draft that carries `limits.max_run_seconds` (the builder sets it beside the
  trigger, empty for the site's) sets it there and is kept without it, so the two never differ.
  A draft without the key leaves the limit as it is. A workflow's first draft
  (`MishkaAutomation.Resources.Changes.StartDraft`) is put the same way, with `put/2`.

  A saved draft never changes the workflow's level: its `limits.level` is kept at the level the
  workflow holds, which only its own recorded actions change (`:raise_level`, `:lower_level` and
  the drop when a raise ends), each written to the ledger (`MishkaAutomation.LevelChange`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> put(Changeset.get_argument(changeset, :draft))
    |> keep_level(changeset.data.level)
  end

  defp keep_level(changeset, level) when is_integer(level) do
    draft =
      changeset
      |> Changeset.get_attribute(:draft)
      |> put_in([Access.key("limits", %{}), "level"], level)

    Changeset.force_change_attributes(changeset, %{draft: draft, level: level})
  end

  defp keep_level(changeset, _level), do: changeset

  @doc "Puts `draft` on the workflow changeset, its run limit on the workflow (see the moduledoc)."
  @spec put(Changeset.t(), map()) :: Changeset.t()
  def put(changeset, draft) do
    case run_limit(draft) do
      {:ok, seconds, kept} ->
        changeset
        |> Changeset.force_change_attribute(:max_run_seconds, seconds)
        |> Draft.put(kept)

      :none ->
        Draft.put(changeset, draft)
    end
  end

  defp run_limit(%{} = draft) do
    with {key, %{} = limits} <- Enum.find(draft, &(elem(&1, 0) in ["limits", :limits])),
         {name, seconds} <-
           Enum.find(limits, &(elem(&1, 0) in ["max_run_seconds", :max_run_seconds])) do
      {:ok, seconds, Map.put(draft, key, Map.delete(limits, name))}
    else
      _none -> :none
    end
  end

  defp run_limit(_draft), do: :none
end
