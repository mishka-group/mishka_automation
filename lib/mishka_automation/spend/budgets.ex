# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Budgets do
  @moduledoc """
  What the Budgets part of Trust and budgets draws (#267, #37), one read for each block: the
  three views, This month, Today and By model. The budget rows themselves are a gervaz table on
  `MishkaAutomation.Budget` (`:rows`), whose own query sums what each spent.

  Every number is a sum of the day lines (`MishkaAutomation.UsageDay`), never of the usage rows
  (`MishkaAutomation.Usage`), except today's hours and runs, which a day line cannot say. The caps
  are the site's own budgets: its month's and its day's (the "daily limit").

  `site_id` nil reads every site at once (a master on All sites, through the `:every_site`
  reads, `actor` the master); a month and a day are then the default zone's, since each site
  keeps its own.
  The reads run as the system on the site they are given: the page asks
  `MishkaAutomation.Spend.Page.reads?/1` first. Only a master reads every site or a site of its
  choosing; anyone else reads only their own site, and a read of another site, or of every site,
  is refused before it queries: its numbers are zeros.

  | Read | Queries |
  |---|---|
  | `month/3` | 2: the month's day lines (in all and for each day) and the site's two caps |
  | `today/3` | 3: today's usage rows by hour (with the runs), the site's two caps, and the workflows that spent most today |
  | `models/3` | 3: the month's models (one row each), then their sums with Knowledge's, the tools' and the coding agents', then the jobs that use them (`MishkaAutomation.ModelJob`; none asked for a month with no model) |
  | `model/4` | 3: the projects one model or kind spent on this month, their sums, and their names |
  | `site_month/3` | 1: the site's month budget with what it spent (New budget's hints); none on All sites |
  """

  require Ash.Expr
  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.{Budget, ModelJob, Project, Spend, Usage, UsageDay, Workflow}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.SiteClock

  @top 4
  @models 8
  @projects 5
  @jobs 500
  @no_jobs %{jobs: [], fallback_of: []}
  @others [:knowledge, :tool, :agent, :eval]

  @typedoc "A kind of spend in By model: a model (`{:model, kind, provider_id, model}`, its provider's kind and id, `:any` on every site), Knowledge's embeds, reranks and recordings, the tools or the coding agents."
  @type part_key ::
          {:model, String.t() | nil, String.t() | :any | nil, String.t() | nil}
          | :knowledge
          | :tool
          | :agent
          | :eval
          | :other

  @doc """
  This month of `site_id` (nil: every site) on its day at `now`: `:spent`, `:unpriced_calls` (its
  calls no full price is known for, which no budget can count), `:cap` (the month
  budget's, nil when none is set), `:day_cap` (the day budget's, the daily limit), `:pct`,
  `:projected` (`MishkaAutomation.Spend.projection/2`), `:left` (what the cap leaves, nil with no
  cap), `:today`, `:first`, `:last`, `:days`: what each day of the month spent, the first day
  first, nil for a day still to come, and `:unpriced_days`, each day's calls with no full price.
  Two queries.
  """
  @spec month(String.t() | nil, map() | nil, DateTime.t()) :: map()
  def month(site_id, actor, now \\ DateTime.utc_now()) do
    today = Spend.today(site_id, now)
    %Date.Range{first: first, last: last} = Spend.days(site_id, {:month, today})

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(day >= ^first and day <= ^today)
      |> Ash.aggregate(month_sums(first, today), Spend.as_system(site_id, actor))
      |> Reads.counted()

    spent = Spend.or_zero(sums[:spent])
    caps = caps(site_id, actor)

    %{
      spent: spent,
      unpriced_calls: sums[:unpriced_calls] || 0,
      cap: caps.month,
      day_cap: caps.day,
      pct: Spend.Page.pct(spent, caps.month),
      projected: Spend.projection(spent, today),
      left: left(caps.month, spent),
      today: today,
      first: first,
      last: last,
      days:
        for day <- Date.range(first, last) do
          case Date.compare(day, today) do
            :gt -> nil
            _past_or_today -> Spend.or_zero(sums[Reads.key(:day, day.day)])
          end
        end,
      unpriced_days:
        for(day <- Date.range(first, last), do: sums[Reads.key(:unpriced, day.day)] || 0)
    }
  end

  defp month_sums(first, today) do
    [{:spent, :sum, field: :cost}, {:unpriced_calls, :sum, field: :unpriced_calls}] ++
      Enum.flat_map(Date.range(first, today), fn day ->
        of_day = Ash.Query.filter(UsageDay, day == ^day)

        [
          {Reads.key(:day, day.day), :sum, field: :cost, query: of_day},
          {Reads.key(:unpriced, day.day), :sum, field: :unpriced_calls, query: of_day}
        ]
      end)
  end

  @doc """
  The site's own caps: its month budget's and its day budget's (the daily limit), each nil when
  none is set; on All sites the sum of every site's. One query.
  """
  @spec caps(String.t() | nil, map() | nil) :: %{month: Decimal.t() | nil, day: Decimal.t() | nil}
  def caps(site_id, actor) do
    of = fn period -> Ash.Query.filter(Budget, scope == :site and period == ^period) end

    sums =
      Budget
      |> reader(site_id, actor)
      |> Ash.Query.filter(scope == :site)
      |> Ash.aggregate(
        [
          {:month, :sum, field: :cap, query: of.(:month)},
          {:months, :count, query: of.(:month)},
          {:day, :sum, field: :cap, query: of.(:day)},
          {:days, :count, query: of.(:day)}
        ],
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    %{month: cap(sums[:months], sums[:month]), day: cap(sums[:days], sums[:day])}
  end

  defp cap(count, %Decimal{} = cap) when is_integer(count) and count > 0, do: cap
  defp cap(_count, _cap), do: nil

  @doc """
  The month budget of one site at `now`, for what New budget says of it: `:cap` (nil when none
  is set) and `:left` (what it leaves this month, nil with no cap). A budget is set for one site,
  so nil `site_id` (All sites) reads nothing and has neither. One query.
  """
  @spec site_month(String.t() | nil, map() | nil, DateTime.t()) :: %{
          cap: Decimal.t() | nil,
          left: Decimal.t() | nil
        }
  def site_month(site_id, actor, now \\ DateTime.utc_now())

  def site_month(nil, _actor, _now), do: %{cap: nil, left: nil}

  def site_month(site_id, actor, now) do
    today = Spend.today(site_id, now)

    Budget
    |> reader(site_id, actor)
    |> Ash.Query.filter(scope == :site and period == :month)
    |> Ash.Query.load(spent: %{today: today, first: Date.beginning_of_month(today)})
    |> Ash.Query.limit(1)
    |> Ash.read_one(Spend.as_system(site_id, actor))
    |> case do
      {:ok, %Budget{cap: cap, spent: spent}} -> %{cap: cap, left: left(cap, Spend.or_zero(spent))}
      _none_or_refused -> %{cap: nil, left: nil}
    end
  end

  @doc """
  Today of `site_id` (nil: every site) at `now`: `:spent` (so far), `:unpriced_calls` (those of
  it no full price is known for), `:day_cap` (the daily
  limit, nil when none is set), `:pct` of it, `:hours_left` until the site's midnight, `:hour`
  (the hour now, 0 to 23), `:hours` (what each of the 24 hours spent, nil for an hour to come),
  `:unpriced_hours` (each hour's calls with no full price),
  and `:spenders`: the workflows that spent most today (`%{id:, name:, site_id:, cost:, runs:}`,
  at most four) and `:rest` (`%{cost:, runs:}`, everything else). Three queries.
  """
  @spec today(String.t() | nil, map() | nil, DateTime.t()) :: map()
  def today(site_id, actor, now \\ DateTime.utc_now()) do
    zone = SiteClock.zone(site_id)
    local = SiteClock.shift(now, zone)
    day = DateTime.to_date(local)
    start = SiteClock.starts_at(day, zone)
    ends = day |> Date.add(1) |> SiteClock.starts_at(zone)
    hours = hours(start, ends, zone)
    hour = local.hour

    sums =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(inserted_at >= ^start and inserted_at < ^ends)
      |> Ash.Query.filter(day == ^day)
      |> Ash.aggregate(hour_sums(hours), Spend.as_system(site_id, actor))
      |> Reads.counted()

    spent = Spend.or_zero(sums[:spent])
    caps = caps(site_id, actor)
    spenders = spenders(site_id, actor, day, start)
    runs = sums[:runs] || 0

    %{
      spent: spent,
      unpriced_calls: sums[:unpriced_calls] || 0,
      day_cap: caps.day,
      pct: Spend.Page.pct(spent, caps.day),
      hour: hour,
      hours_left: ceil(DateTime.diff(ends, now) / 3600),
      day: day,
      zone: zone,
      hours:
        for index <- 0..23 do
          if index <= hour,
            do: hours |> of_hour(index, :hour, sums) |> Enum.reduce(&Decimal.add/2)
        end,
      unpriced_hours:
        for(index <- 0..23, do: hours |> of_hour(index, :unpriced, sums) |> Enum.sum()),
      spenders: spenders,
      rest: %{
        cost: spenders |> Enum.reduce(spent, &Decimal.sub(&2, &1.cost)) |> Decimal.max(0),
        runs: max(runs - Enum.reduce(spenders, 0, &(&1.runs + &2)), 0)
      }
    }
  end

  # The hours of the day as `{place, from, the hour the clock reads}`: 23 or 25 of them on the day the
  # clock changes, when one hour of the 24 is left out or read twice; a part of one where a zone's
  # change is of half an hour.
  defp hours(start, ends, zone) do
    for place <- 0..(ceil(DateTime.diff(ends, start) / 3600) - 1),
        from = DateTime.add(start, place, :hour),
        do: {place, from, SiteClock.shift(from, zone).hour}
  end

  defp of_hour(hours, index, :hour, sums),
    do: [
      Decimal.new(0)
      | for({place, _from, ^index} <- hours, do: Spend.or_zero(sums[Reads.key(:hour, place)]))
    ]

  defp of_hour(hours, index, :unpriced, sums),
    do: for({place, _from, ^index} <- hours, do: sums[Reads.key(:unpriced, place)] || 0)

  defp hour_sums(hours) do
    [
      {:spent, :sum, field: :cost},
      {:unpriced_calls, :count, query: unpriced(Usage)},
      {:runs, :count, field: :run_id, uniq?: true}
    ] ++
      Enum.flat_map(hours, fn {index, from, _read} ->
        to = DateTime.add(from, 1, :hour)
        of_hour = Ash.Query.filter(Usage, inserted_at >= ^from and inserted_at < ^to)

        [
          {Reads.key(:hour, index), :sum, field: :cost, query: of_hour},
          {Reads.key(:unpriced, index), :count, query: unpriced(of_hour)}
        ]
      end)
  end

  defp unpriced(query), do: Ash.Query.filter(query, cost_from in [:none, :partial])

  # The workflows that spent most today, each with its runs today: one read of the workflows,
  # their spend summed from the day lines and their runs counted from the usage rows in the same
  # query, only those that spent. The sum is compared as a decimal: a bare `> 0` made Postgres
  # cast it to a bigint, so a workflow that spent under half a dollar counted as nothing.
  defp spenders(site_id, actor, day, start) do
    spent =
      Ash.Expr.expr(
        type(
          fragment(
            "(SELECT COALESCE(SUM(d.cost), 0) FROM mishka_automation_usage_days AS d WHERE d.site_id = ? AND d.day = (?)::date AND d.workflow_id = ?)",
            site_id,
            ^day,
            id
          ),
          :decimal
        )
      )

    runs =
      Ash.Expr.expr(
        fragment(
          "(SELECT count(DISTINCT u.run_id) FROM mishka_automation_usages AS u WHERE u.site_id = ? AND u.inserted_at >= ? AND u.day = (?)::date AND u.workflow_id = ?)",
          site_id,
          ^start,
          ^day,
          id
        )
      )

    Workflow
    |> workflows(site_id, actor)
    |> Ash.Query.filter(^spent > ^Decimal.new(0))
    |> Ash.Query.calculate(:spent_today, :decimal, spent)
    |> Ash.Query.calculate(:runs_today, :integer, runs)
    |> Ash.Query.sort([{Ash.Sort.expr_sort(^spent, :decimal), :desc}, id: :asc])
    |> Ash.Query.select([:id, :name, :site_id])
    |> Ash.Query.limit(@top)
    |> Ash.read(Spend.as_system(site_id, actor))
    |> case do
      {:ok, rows} ->
        Enum.map(rows, fn workflow ->
          %{
            id: workflow.id,
            name: workflow.name,
            site_id: workflow.site_id,
            cost: Spend.or_zero(workflow.calculations[:spent_today]),
            runs: workflow.calculations[:runs_today] || 0
          }
        end)

      {:error, _error} ->
        []
    end
  end

  defp workflows(query, nil, actor),
    do:
      query
      |> Ash.Query.for_read(:read_any, %{}, actor: actor, authorize?: false)
      |> fence(nil, actor)

  defp workflows(query, site_id, actor),
    do:
      query
      |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
      |> fence(site_id, actor)

  @doc """
  This month of `site_id` (nil: every site) by model: `:spent` (every kind), `:parts`, each
  `%{key:, kind:, provider:, model:, cost:, calls:, unpriced_calls:, share:}` (`provider` its kind,
  `share` in percent of the spend), a model's also with `:provider_id`, `:provider_name` and `:jobs` and `:fallback_of`, the keys of the jobs of the
  site it does now and of those that fall back to it (`MishkaAutomation.ModelJob`), the models that
  spent most first (at most eight; the rest in one part, `:other`), then what Knowledge spent (its
  embeds, reranks and recordings, never mixed with the models' answers), the tools that cost money and the
  coding agents. On one site each provider has its own line for a model; on every site, where each site
  has providers of its own, a model is one line for a kind of provider. Three queries.
  """
  @spec models(String.t() | nil, map() | nil, DateTime.t()) :: %{
          spent: Decimal.t(),
          parts: [map()]
        }
  def models(site_id, actor, now \\ DateTime.utc_now()) do
    {first, today} = month_so_far(site_id, now)

    month =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(day >= ^first and day <= ^today)

    named = used(month, site_id, actor)
    used = Enum.map(named, &elem(&1, 0))

    sums =
      month
      |> Ash.aggregate(model_sums(used), Spend.as_system(site_id, actor))
      |> Reads.counted()

    spent = Spend.or_zero(sums[:spent])

    models =
      named
      |> Enum.with_index()
      |> Enum.map(fn {{{kind, provider_id, model}, name}, index} ->
        {:model, kind, provider_id, model}
        |> part(sums, Reads.key(:model, index), spent)
        |> Map.merge(%{provider_id: provider_id, provider_name: name})
      end)
      |> Enum.sort_by(& &1.cost, {:desc, Decimal})

    jobs = jobs_of(used, site_id, actor)

    shown =
      models
      |> Enum.take(@models)
      |> Enum.map(
        &Map.merge(&1, Map.get(jobs, {&1.provider, &1.provider_id, &1.model}, @no_jobs))
      )

    other_cost =
      shown
      |> Enum.reduce(Spend.or_zero(sums[:model_cost]), &Decimal.sub(&2, &1.cost))
      |> Decimal.max(0)

    other_calls =
      max((sums[:model_calls] || 0) - Enum.reduce(shown, 0, &(&1.calls + &2)), 0)

    other_unpriced =
      max((sums[:model_unpriced] || 0) - Enum.sum_by(shown, & &1.unpriced_calls), 0)

    other =
      case other_calls do
        0 ->
          []

        _some ->
          [
            part(
              :other,
              %{cost: other_cost, calls: other_calls, unpriced_calls: other_unpriced},
              spent
            )
          ]
      end

    %{
      spent: spent,
      parts:
        shown ++
          other ++
          Enum.map(@others, &part(&1, sums, Reads.key(:kind, &1), spent))
    }
  end

  @doc """
  What Knowledge spent this month on `site_id`, its embeds, reranks and recordings: `:cost`, `:calls` and
  `:unpriced_calls`, the same numbers as its part of `models/3`. One query.
  """
  @spec knowledge(String.t(), map() | nil, DateTime.t()) :: %{
          cost: Decimal.t(),
          calls: non_neg_integer(),
          unpriced_calls: non_neg_integer()
        }
  def knowledge(site_id, actor, now \\ DateTime.utc_now()) do
    {first, today} = month_so_far(site_id, now)

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(day >= ^first and day <= ^today)
      |> of_part(:knowledge)
      |> Ash.aggregate(
        [
          {:cost, :sum, field: :cost},
          {:calls, :sum, field: :calls},
          {:unpriced_calls, :sum, field: :unpriced_calls}
        ],
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    %{
      cost: Spend.or_zero(sums[:cost]),
      calls: sums[:calls] || 0,
      unpriced_calls: sums[:unpriced_calls] || 0
    }
  end

  @doc """
  The last day Knowledge had an answer from `model` on `site_id`, nil when it never had one: since
  when a model that cannot be called now is silent. One query.
  """
  @spec knowledge_last(String.t(), map() | nil, String.t()) :: Date.t() | nil
  def knowledge_last(site_id, actor, model) do
    UsageDay
    |> reader(site_id, actor)
    |> Ash.Query.filter(model == ^model)
    |> of_part(:knowledge)
    |> Ash.aggregate([{:last, :max, field: :day}], Spend.as_system(site_id, actor))
    |> Reads.counted()
    |> Map.get(:last)
  end

  # The models a month used, each `{{kind, provider_id, model}, the provider's name}`. On every site
  # (`site_id` nil) a provider is its kind alone: `:any` of them, with no name.
  defp used(month, nil, actor) do
    month
    |> Ash.Query.filter(kind == :model)
    |> Ash.Query.distinct([:provider, :model])
    |> Ash.Query.select([:provider, :model])
    |> Ash.Query.limit(@models * 4)
    |> Ash.read(Spend.as_system(nil, actor))
    |> case do
      {:ok, rows} -> Enum.map(rows, &{{&1.provider, :any, &1.model}, nil})
      {:error, _error} -> []
    end
  end

  defp used(month, site_id, actor) do
    month
    |> Ash.Query.filter(kind == :model)
    |> Ash.Query.distinct([:provider, :provider_id, :model])
    |> Ash.Query.select([:provider, :provider_id, :model])
    |> Ash.Query.calculate(:provider_name, :string, Ash.Expr.expr(model_provider.name))
    |> Ash.Query.limit(@models * 4)
    |> Ash.read(Spend.as_system(site_id, actor))
    |> case do
      {:ok, rows} ->
        Enum.map(
          rows,
          &{{&1.provider, &1.provider_id, &1.model}, &1.calculations[:provider_name]}
        )

      {:error, _error} ->
        []
    end
  end

  # The jobs of each of `used`, by their keys, in one query: those of its provider, or, for one with
  # no provider's id, of its kind. On All sites a job many sites give one model is one.
  defp jobs_of([], _site_id, _actor), do: %{}

  defp jobs_of(used, site_id, actor) do
    names = used |> Enum.map(&elem(&1, 2)) |> Enum.reject(&is_nil/1)

    ModelJob
    |> job_reader(site_id, actor)
    |> Ash.Query.filter(model.model_id in ^names or fallback.model_id in ^names)
    |> Ash.Query.select([:job])
    |> Ash.Query.calculate(:model_name, :string, Ash.Expr.expr(model.model_id))
    |> Ash.Query.calculate(:model_kind, :string, Ash.Expr.expr(model.provider.kind))
    |> Ash.Query.calculate(:model_provider, :uuid, Ash.Expr.expr(model.provider_id))
    |> Ash.Query.calculate(:fallback_name, :string, Ash.Expr.expr(fallback.model_id))
    |> Ash.Query.calculate(:fallback_kind, :string, Ash.Expr.expr(fallback.provider.kind))
    |> Ash.Query.calculate(:fallback_provider, :uuid, Ash.Expr.expr(fallback.provider_id))
    |> Ash.Query.sort(job: :asc)
    |> Ash.Query.limit(@jobs)
    |> Ash.read(Spend.as_system(site_id, actor))
    |> case do
      {:ok, rows} ->
        does = by_model(rows, :model_provider, :model_kind, :model_name)
        falls = by_model(rows, :fallback_provider, :fallback_kind, :fallback_name)

        Map.new(used, fn {kind, provider_id, model} = key ->
          of = {(is_binary(provider_id) && provider_id) || kind, model}
          {key, %{jobs: Map.get(does, of, []), fallback_of: Map.get(falls, of, [])}}
        end)

      {:error, _error} ->
        %{}
    end
  end

  # Each job under its model twice: with the provider's id, and with its kind (`anthropic`,
  # `openai_compatible`), which is how a usage row with no id names it.
  defp by_model(rows, provider_id, kind, name) do
    rows
    |> Enum.flat_map(fn %{calculations: of, job: job} ->
      [{{of[provider_id], of[name]}, job}, {{of[kind], of[name]}, job}]
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, jobs} -> {key, Enum.uniq(jobs)} end)
  end

  defp job_reader(query, nil, actor),
    do:
      query
      |> Ash.Query.for_read(:master_read, %{}, actor: actor, authorize?: false)
      |> fence(nil, actor)

  defp job_reader(query, site_id, actor),
    do:
      query
      |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
      |> fence(site_id, actor)

  defp model_sums(used) do
    models = Ash.Query.filter(UsageDay, kind == :model)

    [
      {:spent, :sum, field: :cost},
      {:model_cost, :sum, field: :cost, query: models},
      {:model_calls, :sum, field: :calls, query: models},
      {:model_unpriced, :sum, field: :unpriced_calls, query: models}
    ] ++
      Enum.flat_map(Enum.with_index(used), fn {{kind, provider_id, model}, index} ->
        of_pair = of_model(models, kind, provider_id, model)
        key = Reads.key(:model, index)

        [
          {Reads.key(key, :cost), :sum, field: :cost, query: of_pair},
          {Reads.key(key, :calls), :sum, field: :calls, query: of_pair},
          {Reads.key(key, :unpriced), :sum, field: :unpriced_calls, query: of_pair}
        ]
      end) ++
      Enum.flat_map(@others, fn kind ->
        of_kind = Ash.Query.filter(UsageDay, kind == ^kind)
        key = Reads.key(:kind, kind)

        [
          {Reads.key(key, :cost), :sum, field: :cost, query: of_kind},
          {Reads.key(key, :calls), :sum, field: :calls, query: of_kind},
          {Reads.key(key, :unpriced), :sum, field: :unpriced_calls, query: of_kind}
        ]
      end)
  end

  defp of_model(query, kind, :any, model), do: pair(query, kind, model)

  defp of_model(query, kind, nil, model),
    do: query |> pair(kind, model) |> Ash.Query.filter(is_nil(provider_id))

  defp of_model(query, kind, provider_id, model),
    do: query |> pair(kind, model) |> Ash.Query.filter(provider_id == ^provider_id)

  defp pair(query, nil, nil), do: Ash.Query.filter(query, is_nil(provider) and is_nil(model))
  defp pair(query, nil, model), do: Ash.Query.filter(query, is_nil(provider) and model == ^model)

  defp pair(query, provider, nil),
    do: Ash.Query.filter(query, provider == ^provider and is_nil(model))

  defp pair(query, provider, model),
    do: Ash.Query.filter(query, provider == ^provider and model == ^model)

  defp part(key, sums, prefix, spent),
    do:
      part(
        key,
        %{
          cost: Spend.or_zero(sums[Reads.key(prefix, :cost)]),
          calls: sums[Reads.key(prefix, :calls)] || 0,
          unpriced_calls: sums[Reads.key(prefix, :unpriced)] || 0
        },
        spent
      )

  defp part(key, %{cost: cost, calls: calls, unpriced_calls: unpriced}, spent) do
    {provider, model} = names(key)

    %{
      key: key,
      kind: kind_of(key),
      provider: provider,
      model: model,
      cost: cost,
      calls: calls,
      unpriced_calls: unpriced,
      share: Spend.Page.pct(cost, (Decimal.compare(spent, 0) == :gt && spent) || nil)
    }
  end

  defp names({:model, provider, _provider_id, model}), do: {provider, model}
  defp names(_kind), do: {nil, nil}

  defp kind_of({:model, _provider, _provider_id, _model}), do: :model
  defp kind_of(kind), do: kind

  @doc """
  Where one part of `models/3` (`key`: a `t:part_key/0`, as `{:model, kind, provider_id, model}`, `:knowledge`,
  `:tool`, `:agent` or `:other`) went this month on `site_id` (nil: every site): the projects it spent most on, at
  most five (`%{id:, name:, cost:}`), `:rest` for the spend of no project or of the others, and
  `:unpriced_calls`, those no full price is known for.
  Three queries; none for `:other`.
  """
  @spec model(String.t() | nil, map() | nil, part_key(), DateTime.t()) :: %{
          projects: [map()],
          rest: Decimal.t(),
          unpriced_calls: non_neg_integer()
        }
  def model(site_id, actor, key, now \\ DateTime.utc_now())

  def model(_site_id, _actor, :other, _now),
    do: %{projects: [], rest: Decimal.new(0), unpriced_calls: 0}

  def model(site_id, actor, key, now) do
    {first, today} = month_so_far(site_id, now)

    of_key =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(day >= ^first and day <= ^today)
      |> of_part(key)

    ids =
      of_key
      |> Ash.Query.filter(not is_nil(project_id))
      |> Ash.Query.distinct([:project_id])
      |> Ash.Query.select([:project_id])
      |> Ash.Query.limit(@projects * 4)
      |> Ash.read(Spend.as_system(site_id, actor))
      |> case do
        {:ok, rows} -> Enum.map(rows, & &1.project_id)
        {:error, _error} -> []
      end

    sums =
      of_key
      |> Ash.aggregate(
        [{:all, :sum, field: :cost}, {:unpriced_calls, :sum, field: :unpriced_calls}] ++
          (ids
           |> Enum.with_index()
           |> Enum.map(fn {id, index} ->
             {Reads.key(:project, index), :sum,
              field: :cost, query: Ash.Query.filter(UsageDay, project_id == ^id)}
           end)),
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    names = project_names(ids)

    projects =
      ids
      |> Enum.with_index()
      |> Enum.map(fn {id, index} ->
        %{id: id, name: names[id], cost: Spend.or_zero(sums[Reads.key(:project, index)])}
      end)
      |> Enum.sort_by(& &1.cost, {:desc, Decimal})
      |> Enum.take(@projects)

    %{
      projects: projects,
      unpriced_calls: sums[:unpriced_calls] || 0,
      rest:
        projects
        |> Enum.reduce(Spend.or_zero(sums[:all]), &Decimal.sub(&2, &1.cost))
        |> Decimal.max(0)
    }
  end

  defp of_part(query, {:model, kind, provider_id, model}),
    do: query |> Ash.Query.filter(kind == :model) |> of_model(kind, provider_id, model)

  defp of_part(query, kind) when kind in @others,
    do: Ash.Query.filter(query, kind == ^kind)

  defp project_names([]), do: %{}

  defp project_names(ids) do
    Project
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :name])
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, rows} -> Map.new(rows, &{&1.id, &1.name})
      {:error, _error} -> %{}
    end
  end

  defp month_so_far(site_id, now) do
    today = Spend.today(site_id, now)
    {Date.beginning_of_month(today), today}
  end

  defp left(nil, _spent), do: nil
  defp left(cap, spent), do: cap |> Decimal.sub(spent) |> Decimal.max(0)

  defp reader(resource, nil, actor),
    do:
      resource
      |> Ash.Query.for_read(:every_site, %{}, actor: actor, authorize?: false)
      |> fence(nil, actor)

  defp reader(resource, site_id, actor),
    do:
      resource
      |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
      |> fence(site_id, actor)

  # The reads run as the system, so who may read which site is checked here, before any query
  # (as `MishkaAutomation.Spend.Page` does): a master reads every site or any one, anyone else
  # only their own; a refused read answers zeros.
  defp fence(query, site_id, actor) do
    case Spend.shown?(site_id, actor) do
      true -> query
      false -> Ash.Query.add_error(query, Ash.Error.Forbidden.exception([]))
    end
  end
end
