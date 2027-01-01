# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.KnowledgeNoteBoard do
  @moduledoc """
  The read of Knowledge's Notes cards, of one site (`MishkaAutomation.KnowledgeNote :board`) or of
  every site (`:master_board`): kept to the filters its arguments name, the last changed first, with
  what a card shows loaded.

  `memory_id`, `scope`, `by` (who added it) and `run` (the notes that run read) keep to what they
  say. `kind` is a word of `MishkaAutomation.Knowledge.NoteForm.kind_words/0` and keeps the notes of
  the kinds it stands for; no word, or an unknown one, keeps every kind.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Knowledge.NoteForm

  @impl true
  def prepare(query, _opts, _context) do
    [:memory_id, :scope, :by, :run, :kind]
    |> Enum.reduce(query, &kept(&2, &1, Ash.Query.get_argument(query, &1)))
    |> Ash.Query.sort(updated_at: :desc, id: :desc)
    |> Ash.Query.load([
      :runs_read,
      :finds,
      memory: [:name],
      project: [:name],
      workflow: [:name]
    ])
  end

  defp kept(query, _argument, nil), do: query
  defp kept(query, :memory_id, id), do: Ash.Query.filter(query, memory_id == ^id)
  defp kept(query, :scope, scope), do: Ash.Query.filter(query, scope == ^scope)
  defp kept(query, :by, id), do: Ash.Query.filter(query, added_by_id == ^id)
  defp kept(query, :run, id), do: Ash.Query.filter(query, exists(reads, run_id == ^id))

  defp kept(query, :kind, word) do
    case NoteForm.kinds(word) do
      [] -> query
      kinds -> Ash.Query.filter(query, kind in ^kinds)
    end
  end
end
