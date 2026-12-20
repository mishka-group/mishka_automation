# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteReach do
  @moduledoc """
  What `MishkaAutomation.KnowledgeNote :reach` does to search, in the note's own transaction, so
  search follows a share request's answer at once:

    * a fresh note that stays fresh keeps its item and its pieces, which take its new memory,
      scope and ids (`KnowledgeItem :restamp`, `KnowledgePiece :restamp`: two updates, no read);
    * a held note made fresh is indexed as an approved one (its private shapes may be found:
      the person who approved it said so, `KnowledgeNoteItem.track/2`);
    * a note held again leaves search (`KnowledgeNoteItem.withdraw/1`).

  A fresh note's held reason is cleared.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{KnowledgeItem, KnowledgePiece}
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteItem

  @stamped [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]

  @impl true
  def change(changeset, _opts, _context) do
    was = changeset.data.state

    changeset
    |> then(fn changeset ->
      case Changeset.get_argument(changeset, :state) do
        :fresh -> Changeset.force_change_attribute(changeset, :held_reason, nil)
        _held -> changeset
      end
    end)
    |> Changeset.after_action(fn _changeset, note -> searched(was, note) end)
  end

  defp searched(:fresh, %{state: :fresh} = note), do: restamp(note)
  defp searched(_was, %{state: :fresh} = note), do: KnowledgeNoteItem.track(note, true)
  defp searched(_was, note), do: KnowledgeNoteItem.withdraw(note)

  defp restamp(note) do
    stamp = Map.take(note, @stamped)
    opts = [tenant: note.site_id, authorize?: false, strategy: :atomic, return_errors?: true]

    with %Ash.BulkResult{status: :success} <-
           KnowledgeItem
           |> Ash.Query.filter(note_id == ^note.id)
           |> Ash.bulk_update(:restamp, stamp, opts),
         %Ash.BulkResult{status: :success} <-
           KnowledgePiece
           |> Ash.Query.filter(item.note_id == ^note.id)
           |> Ash.bulk_update(:restamp, stamp, opts) do
      {:ok, note}
    else
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
