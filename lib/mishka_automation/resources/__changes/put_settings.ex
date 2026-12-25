# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutSettings do
  @moduledoc """
  The name and the sentence of what a workflow does, as its Settings tab (#56) saves them: both
  live in its draft's `meta` too (`MishkaAutomation.Workflow.Draft`), where the builder reads
  them, so the draft follows. The sentence changes only when it was given; its steps are never
  touched.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context) do
    draft = changeset.data.draft || %{}

    meta =
      draft
      |> Draft.get(["meta"])
      |> then(&if(is_map(&1), do: &1, else: %{}))
      |> Map.put("name", Changeset.get_attribute(changeset, :name))
      |> described(Changeset.fetch_argument(changeset, :description))

    Draft.put(changeset, Map.put(draft, "meta", meta))
  end

  defp described(meta, {:ok, text}) when text in [nil, ""], do: Map.delete(meta, "description")
  defp described(meta, {:ok, text}), do: Map.put(meta, "description", text)
  defp described(meta, :error), do: meta
end
