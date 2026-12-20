# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.KnowledgeNoteKind do
  @moduledoc """
  The kind filter of Knowledge's Notes cards (`MishkaAutomation.KnowledgeNote :board`): its
  `kind` argument is a word of `MishkaAutomation.Knowledge.NoteForm.kind_words/0` and keeps the
  notes of the kinds it stands for; no word, or an unknown one, keeps every kind.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Knowledge.NoteForm

  @impl true
  def prepare(query, _opts, _context) do
    case query |> Ash.Query.get_argument(:kind) |> NoteForm.kinds() do
      [] -> query
      kinds -> Ash.Query.filter(query, kind in ^kinds)
    end
  end
end
