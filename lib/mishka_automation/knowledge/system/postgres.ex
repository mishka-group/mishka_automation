# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.System.Postgres do
  @moduledoc """
  The built-in memory system, `built_in` (`MishkaAutomation.Knowledge.System`): the pieces in
  `MishkaAutomation.KnowledgePiece` and their vectors in `MishkaAutomation.KnowledgeVector`, in
  the site's own partitions (ADR 0037, point 6).

    * `keep/2` writes an item's pieces by their hashes (`MishkaAutomation.Knowledge.Index`,
      "Idempotent by hash"): a piece whose hash is still there keeps its row and its vectors,
      moved when it moved and given the item's new copies when they changed; the ones that left
      are deleted, only the new ones inserted. At most four queries: the item's pieces, one
      delete, one insert, one update of the moved ones (and one more when copies changed). A new piece
      that another item of the memory keeps for the same readers is remembered there and not kept twice: one read and one
      update more, only when there are new ones.
    * `search/2` runs the retrievers (`"knowledge:retrievers"`, `words` and `meaning`) through
      the reader's own query (`MishkaAutomation.Knowledge.Search.base/2`), so the piece's Ash
      policy is the filter, in SQL, before anything is ranked; their answers fused. The one door
      of search calls `arms/3` instead, to keep each arm's share and "Looked in".
    * `read/2` and `forget/2`: the pieces of some items, read or deleted as the system.
  """

  use MishkaAutomation.Knowledge.System,
    key: "built_in",
    label: "Built in",
    store: "Postgres with pgvector",
    summary: "The memory system that comes with Automation"

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Retriever, Search}
  alias MishkaAutomation.{KnowledgeItem, KnowledgePiece, Plugins}
  alias MishkaAutomation.Settings.SiteLimits

  @stamped [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]

  @impl true
  def keep(pieces, %{site_id: site_id, item_id: item_id} = context) do
    {old, for_it} = site_id |> speaking(item_id) |> Enum.split_with(&(&1.item_id == item_id))
    by_hash = Map.new(old, &{&1.hash, &1})
    new_hashes = MapSet.new(pieces, & &1.hash)
    gone = Enum.reject(old, &MapSet.member?(new_hashes, &1.hash))
    fresh = Enum.reject(pieces, &Map.has_key?(by_hash, &1.hash))
    moved = Enum.filter(pieces, &(by_hash[&1.hash] && by_hash[&1.hash].place != &1.place))

    again(site_id, drop(site_id, item_id, Enum.map(gone, & &1.id)) -- [item_id])
    no_longer_for(site_id, item_id, for_it, fresh)
    {elsewhere, own} = shared(site_id, item_id, fresh, context[:note_id])
    insert(site_id, own)
    move(site_id, item_id, moved, pieces)
    restamp(site_id, item_id, Enum.filter(old, &MapSet.member?(new_hashes, &1.hash)), pieces)

    {:ok,
     %{
       written: length(own),
       kept: length(pieces) - length(fresh),
       dropped: length(gone),
       elsewhere: length(elsewhere)
     }}
  end

  # A piece of another note that spoke for this item and says what this one says no more, or says it
  # to other readers, forgets it.
  defp no_longer_for(site_id, item_id, for_it, fresh) do
    asked = MapSet.new(fresh, &said/1)
    told(site_id, item_id, false, Enum.reject(for_it, &MapSet.member?(asked, said(&1))))
  end

  # The new pieces another note of the memory keeps already for the same readers, which remembers
  # this item from now on, and the rest. A holder that left meanwhile is not answered by the
  # update, so its text is kept here; two notes cut at the same moment may both keep one. A linked
  # record is asked for its own read at each search, so it shares nothing.
  defp shared(_site_id, _item_id, fresh, note_id) when fresh == [] or is_nil(note_id),
    do: {[], fresh}

  defp shared(site_id, item_id, [%{memory_id: memory_id} | _rest] = fresh, _note_id) do
    same = Enum.map(fresh, & &1.same)

    held =
      KnowledgePiece
      |> Ash.Query.filter(memory_id == ^memory_id and same in ^same and item_id != ^item_id)
      |> Ash.Query.filter(item.state == :fresh and not is_nil(item.note_id))
      |> Ash.Query.select([:id, :same, :reach | @stamped])
      |> Ash.read!(tenant: site_id, authorize?: false)

    asked = MapSet.new(fresh, &said/1)
    holders = Enum.filter(held, &MapSet.member?(asked, said(&1)))
    remembered = told(site_id, item_id, true, holders)

    by_said = for holder <- holders, holder.id in remembered, into: MapSet.new(), do: said(holder)
    Enum.split_with(fresh, &MapSet.member?(by_said, said(&1)))
  end

  # What a piece says and who may read it.
  defp said(piece),
    do:
      {piece.same, Enum.sort(Map.get(piece, :reach) || []),
       Enum.map(@stamped, &Map.get(piece, &1))}

  # Answers the ids it updated: a piece that left meanwhile is not among them.
  defp told(_site_id, _item_id, _too, []), do: []

  defp told(site_id, item_id, too, pieces) do
    ids = pieces |> Enum.map(& &1.id) |> Enum.sort()

    %Ash.BulkResult{status: :success, records: updated} =
      KnowledgePiece
      |> Ash.Query.filter(id in ^ids)
      |> Ash.bulk_update(:shared, %{item_id: item_id, too: too},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        select: [:id],
        return_records?: true,
        return_errors?: true
      )

    Enum.map(updated, & &1.id)
  end

  @doc """
  The pieces that say what the note says: its own, and the ones another note of its memory keeps
  for both (`also`).
  """
  @spec of_note(Ash.Query.t() | module(), String.t()) :: Ash.Query.t()
  def of_note(query, note_id) do
    Ash.Query.filter(
      query,
      fragment(
        """
        (? = ANY(ARRAY(SELECT i.id FROM mishka_automation_knowledge_items i WHERE i.note_id = ?))
         OR (? <> '{}' AND ? && ARRAY(SELECT i.id FROM mishka_automation_knowledge_items i WHERE i.note_id = ?)))
        """,
        item_id,
        type(^note_id, :uuid),
        also,
        also,
        type(^note_id, :uuid)
      )
    )
  end

  @doc """
  The pieces of `item_id` leave the readers they had, inside the change's transaction: the other
  items that say the same are cut again, so each keeps its own. Answers whether the item has all
  its text in its own pieces: one whose text another item kept is to be cut again where it goes.
  One read, and nothing more while no piece is shared.
  """
  @spec left(String.t(), String.t()) :: :whole | :part
  def left(item_id, site_id) do
    {own, others} =
      KnowledgePiece
      |> Ash.Query.filter(
        fragment(
          "(? <> '{}' AND (? = ? OR ? = ANY(?)))",
          also,
          item_id,
          type(^item_id, :uuid),
          type(^item_id, :uuid),
          also
        )
      )
      |> Ash.Query.select([:id, :also, :item_id])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.split_with(&(&1.item_id == item_id))

    told(site_id, item_id, false, others)
    speaks_alone(site_id, own)
    if others == [], do: :whole, else: :part
  end

  # Pieces that go to other readers speak for their own item alone, and the others keep their own again.
  defp speaks_alone(site_id, pieces) do
    shared = Enum.filter(pieces, &(&1.also != []))
    alone(site_id, Enum.map(shared, & &1.id))
    again(site_id, Enum.flat_map(shared, & &1.also))
  end

  defp alone(_site_id, []), do: :ok

  defp alone(site_id, ids) do
    %Ash.BulkResult{status: :success} =
      KnowledgePiece
      |> Ash.Query.filter(id in ^ids)
      |> Ash.bulk_update(:alone, %{},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true
      )

    :ok
  end

  defp again(_site_id, []), do: :ok

  defp again(site_id, item_ids) do
    ids = item_ids |> Enum.uniq() |> Enum.sort()

    %Ash.BulkResult{status: :success, records: items} =
      KnowledgeItem
      |> Ash.Query.filter(id in ^ids and state == :fresh)
      |> Ash.bulk_update(:again, %{},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        return_records?: true,
        return_errors?: true
      )

    AshOban.run_triggers(items, :index, tenant: site_id)
    :ok
  end

  @impl true
  def search(%{question: question, filter: filter, limit: limit} = asked, %{reader: reader}) do
    options = %{
      memory_ids: Enum.filter(filter.memory_ids, &(&1 in reader.memory_ids)),
      widest: widest(filter),
      arms: nil,
      space: nil,
      vector: asked[:vector] && {:ok, asked.vector}
    }

    base = Search.base(reader, options)

    reader.site_id
    |> Retriever.planned(fn -> arms(base, question, options |> Map.put(:reader, reader)) end)
    |> Search.fuse()
    |> Enum.take(limit)
    |> Enum.map(&elem(&1, 0))
    |> then(&{:ok, &1})
  end

  # The widest rung of a run's filter: its last.
  defp widest(%{rungs: [_ | _] = rungs}), do: rungs |> List.last() |> Map.fetch!(:scope)
  defp widest(_filter), do: :site

  @doc """
  Each ready retriever's answer through `base`, as `{key, answer}` in the retrievers' order:
  `words` always, `meaning` when the site has a live space (or the pinned `space`), only the
  keys of `arms` when it is a list. An arm that fails is left out. Each answers at most the
  site's "Pieces each Knowledge search arm answers"; run it in `Retriever.planned/2`.
  """
  @spec arms(Ash.Query.t(), map(), map()) :: [{String.t(), map()}]
  def arms(base, question, %{reader: reader} = options) do
    for retriever <- Plugins.all(:knowledge_retrievers),
        key = Plugins.key(retriever),
        is_nil(options.arms) or key in options.arms,
        ready?(retriever, key, reader, options.space),
        {:ok, answer} <- [
          retriever.retrieve(base, question, %{
            limit: SiteLimits.knowledge_candidates(reader.site_id),
            reader: reader,
            widest: options[:widest] || :site,
            space: options.space,
            vector: options[:vector]
          })
        ],
        do: {key, answer}
  end

  # A pinned space makes the meaning arm ready when it has its size; every other arm, and the
  # meaning arm with no pinned space, answers its own `ready?/1`.
  defp ready?(_retriever, "meaning", _reader, %{dimensions: size}) when is_integer(size), do: true
  defp ready?(retriever, _key, reader, _space), do: Retriever.ready?(retriever, reader.site_id)

  @impl true
  def read(item_ids, %{site_id: site_id}) do
    KnowledgePiece
    |> Ash.Query.filter(item_id in ^item_ids)
    |> Ash.Query.sort(item_id: :asc, place: :asc)
    |> Ash.read(tenant: site_id, authorize?: false)
  end

  @impl true
  def forget([], _context), do: :ok

  def forget(item_ids, %{site_id: site_id}) do
    pieces = Ash.Query.filter(KnowledgePiece, item_id in ^item_ids)
    Enum.each(item_ids, &left(&1, site_id))
    drop_all(pieces, site_id)
    :ok
  end

  # The item's own pieces, and the ones of other notes that speak for it too.
  defp speaking(site_id, item_id) do
    KnowledgePiece
    |> Ash.Query.filter(
      item_id == ^item_id or
        (fragment("? <> '{}'", also) and fragment("? = ANY(?)", type(^item_id, :uuid), also))
    )
    |> Ash.Query.select([:id, :hash, :place, :item_id, :same, :also, :reach | @stamped])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  # Answers the other items the dropped pieces spoke for, as they stood when they left.
  defp drop(_site_id, _item_id, []), do: []

  defp drop(site_id, item_id, ids),
    do:
      KnowledgePiece
      |> Ash.Query.filter(item_id == ^item_id and id in ^ids)
      |> drop_all(site_id)

  defp drop_all(query, site_id) do
    %Ash.BulkResult{status: :success, records: dropped} =
      Ash.bulk_destroy(query, :drop, %{},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        select: [:id, :also],
        return_records?: true,
        return_errors?: true
      )

    Enum.flat_map(dropped, & &1.also)
  end

  defp insert(_site_id, []), do: :ok

  defp insert(site_id, pieces) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_create(pieces, KnowledgePiece, :keep,
        tenant: site_id,
        authorize?: false,
        return_records?: false,
        return_errors?: true,
        batch_size: 500
      )

    :ok
  end

  defp move(_site_id, _item_id, [], _pieces), do: :ok

  defp move(site_id, item_id, moved, pieces) do
    hashes = Enum.map(moved, & &1.hash)

    %Ash.BulkResult{status: :success} =
      KnowledgePiece
      |> Ash.Query.filter(item_id == ^item_id and hash in ^hashes)
      |> Ash.bulk_update(:move, %{hashes: Enum.map(pieces, & &1.hash)},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true
      )

    :ok
  end

  # A kept piece of a note that moved, or was placed by its capture, takes the item's new copies,
  # so search filters it by the memory and scope the note is in now: one update, none when no
  # copy changed.
  defp restamp(_site_id, _item_id, [], _pieces), do: :ok

  defp restamp(site_id, item_id, kept, [piece | _rest]) do
    stamp = Map.take(piece, @stamped)

    case Enum.reject(kept, &(Map.take(&1, @stamped) == stamp)) do
      [] ->
        :ok

      stale ->
        ids = Enum.map(stale, & &1.id)

        %Ash.BulkResult{status: :success} =
          KnowledgePiece
          |> Ash.Query.filter(item_id == ^item_id and id in ^ids)
          |> Ash.bulk_update(:restamp, stamp,
            tenant: site_id,
            authorize?: false,
            strategy: :atomic,
            return_errors?: true
          )

        speaks_alone(site_id, stale)
    end
  end
end
