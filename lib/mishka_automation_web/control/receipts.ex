# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Receipts do
  @moduledoc """
  The reads of the saved receipts the Control room's log shows beside the runs' lines (#82),
  through `MishkaAutomation.Receipt`'s `:log` (one site) and `:master_log` (a master on All
  sites), as `user`: a receipt the reader may not read is neither a row nor a count.

    * `page/5` - one page of receipts, newest first, keyset-paged. One query.
    * `total/2` - how many receipts the arguments keep. One query.
    * `newer/3` - the receipts saved after a time, what arrived live. One query.
    * `counts/2` - every count the controls show: the operations and the nodes seen in the window
      (one query), then every count in one aggregate query.
    * `days/3` - how many ended how on each of the last 30 days, for the bars. Two queries.
    * `trace/2` - one receipt by its id, for its open trace. One query.
    * `merge/4` - a page of the log from a page of each kind, newest first.

  When the log's arguments keep no receipt (`MishkaAutomation.Receipts.Log.shown?/1`) none of them
  reads the database.
  """

  require Ash.Query

  import Ash.Expr, only: [ref: 1]

  alias MishkaAutomation.Helpers.{Reads, Value}
  alias MishkaAutomation.{Receipt, ReceiptCount}
  alias MishkaAutomation.Receipts.Log, as: ReceiptLog
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.Scope
  alias MishkaAutomation.SiteClock

  @doc """
  One page of receipts for `user` that `args` keeps, newest first, after `after_keyset` when
  given: `{receipts, more?, keyset}`.
  """
  @spec page(map(), map(), String.t() | nil, pos_integer(), list()) ::
          {[struct()], boolean(), String.t() | nil}
  def page(user, args, after_keyset, limit, loads \\ []) do
    case ReceiptLog.shown?(args) do
      true ->
        page = Enum.reject([limit: limit, after: after_keyset], &is_nil(elem(&1, 1)))

        user
        |> query(args)
        |> Ash.Query.load(loads)
        |> Ash.read(Reads.reader(user) ++ [page: page])
        |> case do
          {:ok, %{results: rows, more?: more?}} -> {rows, more?, keyset(List.last(rows))}
          {:error, _error} -> {[], false, nil}
        end

      false ->
        {[], false, nil}
    end
  end

  @doc "How many receipts `args` keeps for `user`: what a file of them will hold. One query."
  @spec total(map(), map()) :: non_neg_integer()
  def total(user, args) do
    with true <- ReceiptLog.shown?(args),
         {:ok, count} <- user |> query(args) |> Ash.count(Reads.reader(user)) do
      count
    else
      _none -> 0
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

  @days 30
  @kinds [verified: [:verified], failed: [:failed], open: [:partial, :unverified]]

  @doc """
  How many receipts ended how on each of the last 30 days, today last, as `user` may read
  them and narrowed by `args`' operation and site: `%{days: [%{day:, verified:, failed:, open:}],
  median: {fastest, slowest}}`, `open` the partly verified and the not verified, `median` the least and
  the greatest median time of an hour, in microseconds, nil when none is counted yet. The days are
  those of the site asked for, else of `user`'s own (`MishkaAutomation.SiteClock`).

  The days are read from the counts (`MishkaAutomation.ReceiptCount`), so they stay after the
  receipts are gone. Yesterday and today are counted from the receipts too, for the night has not
  counted them yet, and the fuller number of the two is shown. Two queries.
  """
  @spec days(map(), map(), DateTime.t()) :: %{
          days: [map()],
          median: {non_neg_integer(), non_neg_integer()} | nil
        }
  def days(user, args, now \\ DateTime.utc_now()) do
    kept = Map.take(args, [:op, :site_id])
    zone = kept[:site_id] |> Value.blank() |> Kernel.||(user.site_id) |> SiteClock.zone()
    today = now |> SiteClock.shift(zone) |> DateTime.to_date()
    days = today |> Date.add(1 - @days) |> Date.range(today) |> Enum.with_index()
    counted = user |> counts_query(kept) |> aggregated(:hour, user, days, zone)
    late = Enum.filter(days, fn {_day, index} -> index >= @days - 2 end)
    kept = user |> query(kept) |> aggregated(:finished_at, user, late, zone)

    %{
      days:
        for {day, index} <- days do
          [numbers(counted, index), numbers(kept, index)]
          |> Enum.max_by(&(&1 |> Map.values() |> Enum.sum()))
          |> Map.put(:day, day)
        end,
      median: median(counted)
    }
  end

  defp numbers(counts, index),
    do: Map.new(@kinds, fn {kind, _of} -> {kind, counts[Reads.key(kind, index)] || 0} end)

  defp median(%{fastest: fastest, slowest: slowest}) when is_integer(fastest),
    do: {fastest, slowest}

  defp median(_none), do: nil

  defp counts_query(user, kept) do
    action = if Scope.master?(user), do: :every_site, else: :read

    Enum.reduce(
      kept,
      Ash.Query.for_read(ReceiptCount, action, %{}, Reads.reader(user)),
      fn
        {_key, none}, query when none in [nil, ""] -> query
        {:op, op}, query -> Ash.Query.filter(query, operation == ^op)
        {:site_id, site_id}, query -> Ash.Query.filter(query, site_id == ^site_id)
      end
    )
  end

  # A count of each kind on each day, in one read.
  defp aggregated(%{resource: resource} = query, field, user, days, zone) do
    {first, _index} = hd(days)

    aggregates =
      for {day, index} <- days, {kind, statuses} <- @kinds do
        {from, to} = {SiteClock.starts_at(day, zone), SiteClock.starts_at(Date.add(day, 1), zone)}

        of =
          Ash.Query.filter(
            resource,
            status in ^statuses and ^ref(field) >= ^from and ^ref(field) < ^to
          )

        aggregate(resource, Reads.key(kind, index), of)
      end

    query
    |> Ash.Query.filter(^ref(field) >= ^SiteClock.starts_at(first, zone))
    |> Ash.Query.unset([:sort])
    |> Ash.aggregate(aggregates ++ medians(resource), Reads.reader(user))
    |> Reads.counted()
  end

  defp aggregate(ReceiptCount, name, of), do: {name, :sum, query: of, field: :count}
  defp aggregate(Receipt, name, of), do: {name, :count, query: of}

  defp medians(ReceiptCount),
    do: [{:fastest, :min, field: :median_us}, {:slowest, :max, field: :median_us}]

  defp medians(Receipt), do: []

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
