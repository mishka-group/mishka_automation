# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Page do
  @moduledoc """
  What the pages draw of spend (#268): the Overview's "Spend this month" and "Fuel", the Control
  room's model calls, spend and Budgets box and a trace's tokens and cost, and one person's days
  of "Usage this month". People's Spend column, a person's Spend tile and their steps on their
  own agent are numbers of the people's own read (`MishkaAutomation.People.Roster`), so a page of
  people costs no query of its own.

  Every read is one aggregate query, never a read of rows: the day lines
  (`MishkaAutomation.UsageDay`) for a month or a person's days, the usage rows
  (`MishkaAutomation.Usage`) only for what a day line cannot say, the last two minutes and one
  run. A site's budgets are one more aggregate. `site_id` nil reads every site at once (a master
  on All sites, through the `:every_site` reads, `actor` the master); a month is then the
  month of UTC, since each site keeps its own day.

  The reads run as the system on the site they are given: a page asks `reads?/1` first, and
  shows no number of spend to a person who may not read usage (`MishkaAutomation.Usage.readers/0`).
  Only a master (`MishkaCmsCore.Accounts.Helper.master_user?/1`) reads every site or a site of
  its choosing; anyone else reads only their own site, and a read of another site, or of every
  site, is refused before it queries: its numbers are zeros.

  | Read | Queries |
  |---|---|
  | `month/3` | 2: the month's day lines (in all, and by kind) and the site's budget |
  | `days/4` | 1: the person's day lines of 14 days |
  | `live/3` | 1: the calls of the last two minutes |
  | `run/3` | 1: the run's calls |
  """

  require Ash.Query

  alias MishkaAutomation.{Budget, Spend, Usage, UsageDay}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.Helper

  @kinds Usage.kinds()
  @days 14
  @spans 12
  @span 10

  @typedoc "A kind of call's part of the month: what it cost and how many calls it was."
  @type part :: %{kind: atom(), cost: Decimal.t(), calls: non_neg_integer()}

  @typedoc "The spend of one month, `cap` nil when no budget is set."
  @type month :: %{
          spent: Decimal.t(),
          cap: Decimal.t() | nil,
          pct: float(),
          projected: Decimal.t(),
          today: Date.t(),
          start: Date.t(),
          parts: [part()]
        }

  @doc "Whether `user` may see what is spent: a reader of usage (`MishkaAutomation.Usage.readers/0`)."
  @spec reads?(map() | nil) :: boolean()
  def reads?(user), do: AccessPermissions.match?(user, %{}, permissions: Usage.readers())

  @doc """
  The month of `site_id` (nil: every site) on the site's day at `now`: what it spent, the cap of
  its month budget (the sum of every site's on All sites, nil when none is set), the share of the
  cap spent (0.0 to 100.0), the projection for the month's last day
  (`MishkaAutomation.Spend.projection/2`), its first day and today, and its parts by kind of call
  (`:model`, `:tool`, `:agent`), each with its calls. Two queries.
  """
  @spec month(String.t() | nil, map() | nil, DateTime.t()) :: month()
  def month(site_id, actor, now \\ DateTime.utc_now()) do
    today = Spend.today(site_id, now)
    %Date.Range{first: first, last: last} = Spend.days(site_id, {:month, today})

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(day >= ^first and day <= ^last)
      |> Ash.aggregate(month_sums(), opts(site_id, actor))
      |> Reads.counted()

    spent = decimal(sums[:spent])
    cap = cap(site_id, actor)

    %{
      spent: spent,
      cap: cap,
      pct: pct(spent, cap),
      projected: Spend.projection(spent, today),
      today: today,
      start: first,
      parts:
        for kind <- @kinds do
          %{
            kind: kind,
            cost: decimal(sums[Reads.key(:cost, kind)]),
            calls: sums[Reads.key(:calls, kind)] || 0
          }
        end
    }
  end

  defp month_sums do
    [{:spent, :sum, field: :cost}] ++
      Enum.flat_map(@kinds, fn kind ->
        of_kind = Ash.Query.filter(UsageDay, kind == ^kind)

        [
          {Reads.key(:cost, kind), :sum, field: :cost, query: of_kind},
          {Reads.key(:calls, kind), :sum, field: :calls, query: of_kind}
        ]
      end)
  end

  defp cap(site_id, actor) do
    Budget
    |> reader(site_id, actor)
    |> Ash.Query.filter(scope == :site and period == :month)
    |> Ash.aggregate([{:cap, :sum, field: :cap}, {:count, :count}], opts(site_id, actor))
    |> Reads.counted()
    |> case do
      %{count: count, cap: %Decimal{} = cap} when count > 0 -> cap
      _none -> nil
    end
  end

  @doc """
  What `person_id` spent on `site_id` (nil: every site) on each of the last 14 days up to the
  site's day at `now`, the oldest first: `%{first:, costs:}`, `first` the first day. One query.
  """
  @spec days(String.t() | nil, String.t(), map() | nil, DateTime.t()) ::
          %{first: Date.t(), costs: [Decimal.t()]}
  def days(site_id, person_id, actor, now \\ DateTime.utc_now()) do
    today = Spend.today(site_id, now)
    first = Date.add(today, 1 - @days)

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(person_id == ^person_id and day >= ^first and day <= ^today)
      |> Ash.aggregate(day_sums(first), opts(site_id, actor))
      |> Reads.counted()

    %{
      first: first,
      costs: for(index <- 0..(@days - 1), do: decimal(sums[Reads.key(:day, index)]))
    }
  end

  defp day_sums(first) do
    for index <- 0..(@days - 1) do
      day = Date.add(first, index)
      {Reads.key(:day, index), :sum, field: :cost, query: Ash.Query.filter(UsageDay, day == ^day)}
    end
  end

  @doc """
  The calls of `site_id` (nil: every site) around `now`: `:count` and `:tokens` are the model
  calls of the last 60 seconds and their tokens, `:spans` the model calls of each of twelve spans
  of ten seconds over the last two minutes, the oldest first, and `:spend` what every call of
  each span cost. One query, on the usage rows' `(site_id, inserted_at)` index.
  """
  @spec live(String.t() | nil, map() | nil, DateTime.t()) :: %{
          count: non_neg_integer(),
          tokens: non_neg_integer(),
          spans: [non_neg_integer()],
          spend: [Decimal.t()]
        }
  def live(site_id, actor, now \\ DateTime.utc_now()) do
    from = DateTime.add(now, -@spans * @span, :second)
    minute = DateTime.add(now, -60, :second)

    sums =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(inserted_at >= ^from)
      |> Ash.aggregate(live_sums(from, minute), opts(site_id, actor))
      |> Reads.counted()

    %{
      count: sums[:count] || 0,
      tokens: sums[:tokens] || 0,
      spans: for(index <- 0..(@spans - 1), do: sums[Reads.key(:calls, index)] || 0),
      spend: for(index <- 0..(@spans - 1), do: decimal(sums[Reads.key(:spend, index)]))
    }
  end

  defp live_sums(from, minute) do
    last_minute = Ash.Query.filter(Usage, kind == :model and inserted_at >= ^minute)

    [{:count, :count, query: last_minute}, {:tokens, :sum, field: :tokens, query: last_minute}] ++
      Enum.flat_map(0..(@spans - 1), fn index ->
        start = DateTime.add(from, index * @span, :second)
        to = DateTime.add(start, @span, :second)
        span = Ash.Query.filter(Usage, inserted_at >= ^start and inserted_at < ^to)

        [
          {Reads.key(:calls, index), :count, query: Ash.Query.filter(span, kind == :model)},
          {Reads.key(:spend, index), :sum, field: :cost, query: span}
        ]
      end)
  end

  @doc """
  What the run `run_id` of `site_id` (nil: every site) spent: its calls, their tokens and their
  cost. One query, on the usage rows' `run_id` index.
  """
  @spec run(String.t() | nil, String.t(), map() | nil) ::
          %{calls: non_neg_integer(), tokens: non_neg_integer(), cost: Decimal.t()}
  def run(site_id, run_id, actor) do
    sums =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(run_id == ^run_id)
      |> Ash.aggregate(
        [{:calls, :count}, {:tokens, :sum, field: :tokens}, {:cost, :sum, field: :cost}],
        opts(site_id, actor)
      )
      |> Reads.counted()

    %{calls: sums[:calls] || 0, tokens: sums[:tokens] || 0, cost: decimal(sums[:cost])}
  end

  @doc """
  The share of `cap` that `spent` is, in percent from 0.0 to 100.0, rounded to a tenth; 0.0 with
  no cap.

      iex> MishkaAutomation.Spend.Page.pct(Decimal.new("150"), Decimal.new(600))
      25.0
      iex> MishkaAutomation.Spend.Page.pct(Decimal.new(9), nil)
      0.0
  """
  @spec pct(Decimal.t(), Decimal.t() | nil) :: float()
  def pct(_spent, nil), do: 0.0

  def pct(spent, cap) do
    case Decimal.compare(cap, 0) do
      :gt ->
        spent
        |> Decimal.mult(100)
        |> Decimal.div(cap)
        |> Decimal.min(100)
        |> Decimal.round(1)
        |> Decimal.to_float()

      _none ->
        100.0
    end
  end

  @doc """
  A sum in dollars with `places` decimals (2 unless given), as the pages write money:

      iex> MishkaAutomation.Spend.Page.money(Decimal.new("412.6"))
      "$412.60"
      iex> MishkaAutomation.Spend.Page.money(Decimal.new("600"), 0)
      "$600"
      iex> MishkaAutomation.Spend.Page.money(Decimal.new("0.00254"), 4)
      "$0.0025"
  """
  @spec money(Decimal.t(), non_neg_integer()) :: String.t()
  def money(%Decimal{} = value, places \\ 2),
    do: "$" <> (value |> Decimal.round(places) |> Decimal.to_string(:normal))

  @doc ~s(A sum in whole dollars, cut down, as the band's tiles write it: "$412".)
  @spec dollars(Decimal.t()) :: String.t()
  def dollars(%Decimal{} = value),
    do: "$" <> (value |> Decimal.round(0, :down) |> Decimal.to_string(:normal))

  defp reader(resource, site_id, actor) do
    resource
    |> Ash.Query.for_read(action(site_id), %{}, tenant: site_id, actor: actor, authorize?: false)
    |> held(Helper.master_user?(actor) or own_site?(site_id, actor))
  end

  defp action(nil), do: :every_site
  defp action(_site_id), do: :read

  defp own_site?(site_id, %{site_id: site_id}) when is_binary(site_id), do: true
  defp own_site?(_site_id, _actor), do: false

  defp held(query, true), do: query
  defp held(query, false), do: Ash.Query.add_error(query, Ash.Error.Forbidden.exception([]))

  defp opts(site_id, actor), do: [tenant: site_id, actor: actor, authorize?: false]

  defp decimal(%Decimal{} = value), do: value
  defp decimal(nil), do: Decimal.new(0)
  defp decimal(value) when is_integer(value), do: Decimal.new(value)
end
