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
      delete, one insert, one update of the moved ones (and one more when copies changed).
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
  alias MishkaAutomation.{KnowledgePiece, Plugins}
  alias MishkaAutomation.Settings.SiteLimits

  @stamped [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]

  @impl true
  def keep(pieces, %{site_id: site_id, item_id: item_id}) do
    old = old_pieces(site_id, item_id)
    by_hash = Map.new(old, &{&1.hash, &1})
    new_hashes = MapSet.new(pieces, & &1.hash)
    gone = Enum.reject(old, &MapSet.member?(new_hashes, &1.hash))
    fresh = Enum.reject(pieces, &Map.has_key?(by_hash, &1.hash))
    moved = Enum.filter(pieces, &(by_hash[&1.hash] && by_hash[&1.hash].place != &1.place))

    drop(site_id, item_id, Enum.map(gone, & &1.id))
    insert(site_id, fresh)
    move(site_id, item_id, moved, pieces)
    restamp(site_id, item_id, Enum.filter(old, &MapSet.member?(new_hashes, &1.hash)), pieces)

    {:ok, %{written: length(fresh), kept: length(pieces) - length(fresh), dropped: length(gone)}}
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

  def forget(item_ids, %{site_id: site_id}),
    do: KnowledgePiece |> Ash.Query.filter(item_id in ^item_ids) |> drop_all(site_id)

  defp old_pieces(site_id, item_id) do
    KnowledgePiece
    |> Ash.Query.filter(item_id == ^item_id)
    |> Ash.Query.select([:id, :hash, :place | @stamped])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp drop(_site_id, _item_id, []), do: :ok

  defp drop(site_id, item_id, ids),
    do:
      KnowledgePiece
      |> Ash.Query.filter(item_id == ^item_id and id in ^ids)
      |> drop_all(site_id)

  defp drop_all(query, site_id) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_destroy(query, :drop, %{},
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true
      )

    :ok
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

        :ok
    end
  end
end
