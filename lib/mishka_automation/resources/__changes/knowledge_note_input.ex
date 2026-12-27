# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteInput do
  @moduledoc """
  What a person gives on "Add a note" (#233) as the note keeps it: `tag_line`, tags
  split with commas, becomes `tags` (`MishkaAutomation.Knowledge.NoteForm.tags/1`), and
  `old_after`, the days after which it goes old by itself (`"never"`, `"30"`, `"90"`, `"365"`),
  becomes `ends_at`. Neither given, nothing changes, so an agent or a seed sends `tags` and
  `ends_at` as they are.

  "My notebook", offered before the person has one, is sent as their own id
  (`MishkaAutomation.Knowledge.NoteForm.add_options/1`): the note then names no memory and is
  personal, and `MishkaAutomation.Resources.Changes.KnowledgeNoteSave` makes the notebook.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.NoteForm

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> notebook(Changeset.get_attribute(changeset, :memory_id), context.actor)
    |> tagged(Changeset.get_argument(changeset, :tag_line))
    |> ending(Changeset.get_argument(changeset, :old_after))
  end

  # As the save starts, so the form keeps the choice shown while a person types.
  defp notebook(changeset, id, %{id: id}) do
    Changeset.before_transaction(
      changeset,
      &Changeset.force_change_attributes(&1, %{memory_id: nil, scope: :personal})
    )
  end

  defp notebook(changeset, _memory_id, _actor), do: changeset

  defp tagged(changeset, line) when is_binary(line),
    do: Changeset.change_attribute(changeset, :tags, NoteForm.tags(line))

  defp tagged(changeset, _none), do: changeset

  defp ending(changeset, days) when is_binary(days),
    do: Changeset.change_attribute(changeset, :ends_at, NoteForm.ends_at(days))

  defp ending(changeset, _none), do: changeset
end
