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
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context),
    do: put(changeset, Changeset.get_argument(changeset, :draft))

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
