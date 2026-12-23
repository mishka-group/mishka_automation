# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Receipts do
  @moduledoc """
  The reads of the saved receipts the Control room's log shows beside the runs' lines (#82),
  through `MishkaAutomation.Receipt`'s `:log` (one site) and `:master_log` (a master on All
  sites), as `user`: a receipt the reader may not read is neither a row nor a count.

    * `page/4` - one page of receipts, newest first, keyset-paged. One query.
    * `newer/3` - the receipts saved after a time, what arrived live. One query.
    * `counts/2` - every count the controls show: the operations and the nodes seen in the window
      (one query), then every count in one aggregate query.
    * `trace/2` - one receipt by its id, for its open trace. One query.
    * `merge/4` - a page of the log from a page of each kind, newest first.

  When the log's arguments keep no receipt (`MishkaAutomation.Receipts.Log.shown?/1`) none of them
  reads the database.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Receipt
  alias MishkaAutomation.Receipts.Log, as: ReceiptLog
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.Scope

  @doc """
  One page of receipts for `user` that `args` keeps, newest first, after `after_keyset` when
  given: `{receipts, more?, keyset}`.
  """
  @spec page(map(), map(), String.t() | nil, pos_integer()) ::
          {[struct()], boolean(), String.t() | nil}
  def page(user, args, after_keyset, limit) do
    case ReceiptLog.shown?(args) do
      true ->
        page = Enum.reject([limit: limit, after: after_keyset], &is_nil(elem(&1, 1)))

        user
        |> query(args)
        |> Ash.read(Reads.reader(user) ++ [page: page])
        |> case do
          {:ok, %{results: rows, more?: more?}} -> {rows, more?, keyset(List.last(rows))}
          {:error, _error} -> {[], false, nil}
        end

      false ->
        {[], false, nil}
    end
  end

  @doc "The receipts `args` keeps that were saved after `saved_at`, newest first, a page at most."
  @spec newer(map(), map(), DateTime.t() | nil) :: [struct()]
  def newer(user, args, saved_at) do
    case ReceiptLog.shown?(args) do
      true ->
        user
        |> query(args)
        |> after_saved(saved_at)
        |> Ash.Query.limit(40)
        |> Ash.read(Reads.reader(user))
        |> case do
          {:ok, rows} -> rows
          {:error, _error} -> []
        end

      false ->
        []
    end
  end

  defp after_saved(query, %DateTime{} = at), do: Ash.Query.filter(query, saved_at > ^at)
  defp after_saved(query, _none), do: query

  @doc """
  Every count of receipts the log's controls show for `user` and `args`, in one aggregate read:
  `:total` (the window), `:levels` (each level and up, the other filters kept), `:receipt` (the
  Receipts chip: the level and the other filters kept), `:statuses`, `:who`, `:operations` and
  `:nodes` (each with the other receipt filters kept, the counts of their choices). The operations
  and the nodes are those of the receipts in the window, and the one picked.
  """
  @spec counts(map(), map()) :: map()
  def counts(user, args) do
    case ReceiptLog.shown?(Map.delete(args, :source)) do
      true -> counted(user, args)
      false -> empty()
    end
  end

  defp counted(user, args) do
    others = Map.drop(args, [:since, :level, :source])
    {operations, nodes} = seen(user, args)
    base = Ash.Query.new(Receipt)
    keep = fn changes -> ReceiptLog.filter(base, Map.merge(others, changes)) end

    aggregates = [{:total, :count} | aggregates(keep, args, operations, nodes)]

    counts =
      user
      |> query(Map.take(args, [:since, :site_id]))
      |> Ash.Query.unset([:sort])
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    %{
      total: Map.get(counts, :total) || 0,
      levels: Map.new(Log.levels(), &{&1, Map.get(counts, Reads.key(:level, &1)) || 0}),
      receipt: Map.get(counts, :receipt) || 0,
      statuses:
        Map.new(ReceiptLog.statuses(), &{&1, Map.get(counts, Reads.key(:status, &1)) || 0}),
      who: Map.new(ReceiptLog.who(), &{&1, Map.get(counts, Reads.key(:who, &1)) || 0}),
      operations: named(counts, :op, operations, args[:op]),
      nodes: named(counts, :node, nodes, args[:rnode])
    }
  end

  # The names of a select with their counts: the ones with a receipt, and the one picked.
  defp named(counts, prefix, names, picked) do
    names
    |> Enum.with_index()
    |> Enum.map(fn {name, index} -> {name, Map.get(counts, Reads.key(prefix, index)) || 0} end)
    |> Enum.filter(fn {name, count} -> count > 0 or name == picked end)
  end

  # Each count's own filter: the levels with the source, the Receipts chip with the level, and
  # each choice of Status, Who, Operation and Node with the level.
  defp aggregates(keep, args, operations, nodes) do
    level = args[:level]

    levels =
      for level <- Log.levels(),
          do:
            {Reads.key(:level, level), :count,
             query: keep.(%{level: level, source: args[:source]})}

    statuses =
      for status <- ReceiptLog.statuses(),
          do: {Reads.key(:status, status), :count, query: keep.(%{level: level, rstatus: status})}

    who =
      for who <- ReceiptLog.who(),
          do: {Reads.key(:who, who), :count, query: keep.(%{level: level, rsource: who})}

    ops =
      for {name, index} <- Enum.with_index(operations),
          do: {Reads.key(:op, index), :count, query: keep.(%{level: level, op: name})}

    nodes =
      for {name, index} <- Enum.with_index(nodes),
          do: {Reads.key(:node, index), :count, query: keep.(%{level: level, rnode: name})}

    levels ++
      [{:receipt, :count, query: keep.(%{level: level})}] ++
      statuses ++ who ++ ops ++ nodes
  end

  defp empty do
    %{
      total: 0,
      levels: Map.new(Log.levels(), &{&1, 0}),
      receipt: 0,
      statuses: Map.new(ReceiptLog.statuses(), &{&1, 0}),
      who: Map.new(ReceiptLog.who(), &{&1, 0}),
      operations: [],
      nodes: []
    }
  end

  # The operations and the nodes of the receipts the reader may read in the window, at most 100
  # pairs of them: one query.
  defp seen(user, args) do
    rows =
      user
      |> query(Map.take(args, [:since, :site_id]))
      |> Ash.Query.unset([:sort])
      |> Ash.Query.distinct([:operation, :node])
      |> Ash.Query.select([:operation, :node])
      |> Ash.Query.limit(100)
      |> Ash.read(Reads.reader(user))
      |> case do
        {:ok, rows} -> rows
        {:error, _error} -> []
      end

    {names(rows, :operation, args[:op]), names(rows, :node, args[:rnode])}
  end

  defp names(rows, field, picked) do
    rows
    |> Enum.map(&Map.get(&1, field))
    |> Enum.concat(List.wrap(picked))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "The receipt `receipt_id` for `user`, or `{:error, :not_found}` for any refused reader."
  @spec trace(map(), String.t()) :: {:ok, struct()} | {:error, :not_found}
  def trace(user, receipt_id) do
    user
    |> query(%{receipt_id: receipt_id})
    |> Ash.Query.limit(1)
    |> Ash.read(Reads.reader(user))
    |> case do
      {:ok, [receipt]} -> {:ok, receipt}
      _none -> {:error, :not_found}
    end
  end

  @doc """
  A page of the log from a page of each kind: the `limit` newest of `lines` (the runs') and
  `receipts`, by time, and what each kind's next page starts after, `{shown, run_keyset,
  receipt_keyset, more?}`. A kind none of whose rows is shown keeps its keyset (`run_after`,
  `receipt_after`), so a row read and not shown is read again on the next page.
  """
  @spec merge(
          {list(), boolean(), term()},
          {list(), boolean(), term()},
          {term(), term()},
          pos_integer()
        ) ::
          {list(), term(), term(), boolean()}
  def merge(
        {lines, lines_more?, _},
        {receipts, receipts_more?, _},
        {run_after, receipt_after},
        limit
      ) do
    tagged =
      Enum.map(lines, &{:run, &1.at, &1}) ++ Enum.map(receipts, &{:receipt, &1.finished_at, &1})

    sorted = Enum.sort_by(tagged, &elem(&1, 1), {:desc, DateTime})
    {shown, left} = Enum.split(sorted, limit)

    {
      Enum.map(shown, &elem(&1, 2)),
      last_keyset(shown, :run, run_after),
      last_keyset(shown, :receipt, receipt_after),
      left != [] or lines_more? or receipts_more?
    }
  end

  defp last_keyset(shown, kind, fallback) do
    case shown |> Enum.filter(&(elem(&1, 0) == kind)) |> List.last() do
      nil -> fallback
      {_kind, _at, row} -> keyset(row)
    end
  end

  defp query(user, args) do
    action = if Scope.master?(user), do: :master_log, else: :log
    Ash.Query.for_read(Receipt, action, args, Reads.reader(user))
  end

  defp keyset(%{__metadata__: %{keyset: keyset}}), do: keyset
  defp keyset(_row), do: nil
end
