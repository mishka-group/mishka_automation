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

  A fresh note whose memory is kept in another system than before is indexed again into it, and
  its pieces forgotten in the old one (only when a plugin added a store).

  A fresh note's held reason is cleared, and a note that goes to another memory gets the line of a
  move in its history.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.Knowledge.System.Postgres
  alias MishkaAutomation.{KnowledgeItem, KnowledgePiece}
  alias MishkaAutomation.Resources.Changes.{KnowledgeNoteItem, KnowledgeNoteLife}

  @stamped [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]

  @impl true
  def change(changeset, _opts, context) do
    was = changeset.data.state

    changeset
    |> then(fn changeset ->
      case Changeset.get_argument(changeset, :state) do
        :fresh -> Changeset.force_change_attribute(changeset, :held_reason, nil)
        _held -> changeset
      end
    end)
    |> moved(context.actor)
    |> Changeset.after_action(fn changeset, note ->
      searched(was, note, changeset.data.memory_id)
    end)
  end

  defp moved(changeset, actor) do
    case Changeset.changing_attribute?(changeset, :memory_id) do
      true -> KnowledgeNoteLife.logged(changeset, :moved, actor)
      false -> changeset
    end
  end

  defp searched(:fresh, %{state: :fresh} = note, from), do: restamp(note, from)
  defp searched(_was, %{state: :fresh} = note, _from), do: KnowledgeNoteItem.track(note, true)
  defp searched(_was, note, _from), do: KnowledgeNoteItem.withdraw(note)

  # A note whose memory moved between two systems (`MishkaAutomation.Knowledge.System`) leaves
  # its pieces in the old one and is indexed again into the new one, its private shapes as they
  # were allowed; inside one system its copies are restamped in place.
  defp restamp(note, from) do
    case moved_store(note, from) do
      nil -> restamped(note)
      old -> reindexed(note, old)
    end
  end

  defp moved_store(%{memory_id: same}, same), do: nil

  defp moved_store(note, from) do
    case MemorySystem.stores() do
      [] ->
        nil

      _stores ->
        old = MemorySystem.of_memory(note.site_id, from)
        if old == MemorySystem.of_memory(note.site_id, note.memory_id), do: nil, else: old
    end
  end

  defp reindexed(note, old) do
    items =
      KnowledgeItem
      |> Ash.Query.filter(note_id == ^note.id)
      |> Ash.Query.select([:id, :index_private])
      |> Ash.read!(tenant: note.site_id, authorize?: false)

    with :ok <- old.forget(Enum.map(items, & &1.id), %{site_id: note.site_id}) do
      KnowledgeNoteItem.track(note, Enum.any?(items, & &1.index_private))
    end
  end

  defp restamped(note) do
    stamp = Map.take(note, @stamped)
    opts = [tenant: note.site_id, authorize?: false, strategy: :atomic, return_errors?: true]

    with %Ash.BulkResult{status: :success, records: items} <-
           KnowledgeItem
           |> Ash.Query.filter(note_id == ^note.id)
           |> Ash.bulk_update(:restamp, stamp, [return_records?: true] ++ opts),
         %Ash.BulkResult{status: :success} <-
           KnowledgePiece
           |> Ash.Query.filter(item.note_id == ^note.id)
           |> Ash.bulk_update(:restamp, stamp, opts) do
      shared(note, items)
    else
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  # A piece another note of the old memory kept for both stays there, so this one is cut again in
  # the new one (`MishkaAutomation.Knowledge.System.Postgres.left/2`).
  defp shared(note, items) do
    case Enum.filter(items, &(Postgres.left(&1.id, note.site_id) == :part)) do
      [] -> {:ok, note}
      parted -> KnowledgeNoteItem.track(note, Enum.any?(parted, & &1.index_private))
    end
  end
end
