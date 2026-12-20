# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteInput do
  @moduledoc """
  The two inputs a person types on "Add a note" (#233) as the note keeps them: `tag_line`, tags
  split with commas, becomes `tags` (`MishkaAutomation.Knowledge.NoteForm.tags/1`), and
  `old_after`, the days after which it goes old by itself (`"never"`, `"30"`, `"90"`, `"365"`),
  becomes `ends_at`. Neither given, nothing changes, so an agent or a seed sends `tags` and
  `ends_at` as they are.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.NoteForm

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> tagged(Changeset.get_argument(changeset, :tag_line))
    |> ending(Changeset.get_argument(changeset, :old_after))
  end

  defp tagged(changeset, line) when is_binary(line),
    do: Changeset.change_attribute(changeset, :tags, NoteForm.tags(line))

  defp tagged(changeset, _none), do: changeset

  defp ending(changeset, days) when is_binary(days),
    do: Changeset.change_attribute(changeset, :ends_at, NoteForm.ends_at(days))

  defp ending(changeset, _none), do: changeset
end
