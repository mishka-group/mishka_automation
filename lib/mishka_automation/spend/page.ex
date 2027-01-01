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
  Whoever holds the workflow or the run area reads it, a role in a project or none: it is the site's one
  budget, and it says why a run stops.
  Only a master (`MishkaCmsCore.Accounts.Helper.master_user?/1`) reads every site or a site of
  its choosing; anyone else reads only their own site, and a read of another site, or of every
  site, is refused before it queries: its numbers are zeros.

  | Read | Queries |
  |---|---|
  | `month/3` | 2: the month's day lines (in all, and by kind) and the site's budget |
  | `days/4` | 1: the person's day lines of 14 days |
  | `live/3` | 1: the calls of the last two minutes |
  | `run/3` | 1: the run's calls |
  | `step/5` | 2: the sums of one step's calls in a run, and its first calls; 3 for an agent, whose turns hold its tool calls |
  | `usual/4` | 2: the workflow's last 20 runs, and the sums of the step's calls in them; 1 before a run |
  | `workflow_month/2` | 2: the workflow's budgets, and its day lines of the month |
  | `run_budget/2` | 2: the budgets the run counts against, and what each spent |
  | `provider/5` | 2: a model provider's month of day lines, and its refusals of 7 days |
  | `job_calls/6` | 1: the calls of today of each job, to one provider's models |
  | `model_calls/5` | 1: the calls of today of each model of one provider |
  | `models/4` | 1: Settings' Models and providers: each job's calls today, the cache hits and the refusals of 7 days |
  """

  require Ash.Query

  alias MishkaAutomation.{
    AgentTurn,
    Budget,
    ModelProvider,
    Run,
    Spend,
    StepRun,
    Usage,
    UsageDay,
    Workflow
  }

  alias MishkaAutomation.Helpers.Reads
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @kinds Usage.kinds()
  @days 14
  @spans 12
  @span 10

  @typedoc "A kind of call's part of the month: what it cost, how many calls it was and how many of them have no full price."
  @type part :: %{
          kind: atom(),
          cost: Decimal.t(),
          calls: non_neg_integer(),
          unpriced_calls: non_neg_integer()
        }

  @typedoc "The spend of one month, `cap` nil when no budget is set."
  @type month :: %{
          spent: Decimal.t(),
          unpriced_calls: non_neg_integer(),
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
  The month of `site_id` (nil: every site) on the site's day at `now`: what it spent, how many of
  its calls have no full price (`unpriced_calls`, what `MishkaAutomation.Spend.Words` says of them), the cap of
  its month budget (the sum of every site's on All sites, nil when none is set), the share of the
  cap spent (0.0 to 100.0), the projection for the month's last day
  (`MishkaAutomation.Spend.projection/2`), its first day and today, and its parts by kind of call
  (`:model`, `:knowledge`, `:tool`, `:agent`, `:eval`), each with its calls. Two queries.
  """
  @spec month(String.t() | nil, map() | nil, DateTime.t()) :: month()
  def month(site_id, actor, now \\ DateTime.utc_now()) do
    today = Spend.today(site_id, now)
    %Date.Range{first: first, last: last} = Spend.days(site_id, {:month, today})

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(day >= ^first and day <= ^last)
      |> Ash.aggregate(month_sums(), Spend.as_system(site_id, actor))
      |> Reads.counted()

    spent = Spend.or_zero(sums[:spent])
    cap = cap(site_id, actor)

    %{
      spent: spent,
      unpriced_calls: sums[:unpriced_calls] || 0,
      cap: cap,
      pct: pct(spent, cap),
      projected: Spend.projection(spent, today),
      today: today,
      start: first,
      parts:
        for kind <- @kinds do
          %{
            kind: kind,
            cost: Spend.or_zero(sums[Reads.key(:cost, kind)]),
            calls: sums[Reads.key(:calls, kind)] || 0,
            unpriced_calls: sums[Reads.key(:unpriced, kind)] || 0
          }
        end
    }
  end

  defp month_sums do
    [{:spent, :sum, field: :cost}, {:unpriced_calls, :sum, field: :unpriced_calls}] ++
      Enum.flat_map(@kinds, fn kind ->
        of_kind = Ash.Query.filter(UsageDay, kind == ^kind)

        [
          {Reads.key(:cost, kind), :sum, field: :cost, query: of_kind},
          {Reads.key(:calls, kind), :sum, field: :calls, query: of_kind},
          {Reads.key(:unpriced, kind), :sum, field: :unpriced_calls, query: of_kind}
        ]
      end)
  end

  defp cap(site_id, actor) do
    Budget
    |> reader(site_id, actor)
    |> Ash.Query.filter(scope == :site and period == :month)
    |> Ash.aggregate(
      [{:cap, :sum, field: :cap}, {:count, :count}],
      Spend.as_system(site_id, actor)
    )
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
      |> Ash.aggregate(day_sums(first), Spend.as_system(site_id, actor))
      |> Reads.counted()

    %{
      first: first,
      costs: for(index <- 0..(@days - 1), do: Spend.or_zero(sums[Reads.key(:day, index)]))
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
      |> Ash.aggregate(live_sums(from, minute), Spend.as_system(site_id, actor))
      |> Reads.counted()

    %{
      count: sums[:count] || 0,
      tokens: sums[:tokens] || 0,
      spans: for(index <- 0..(@spans - 1), do: sums[Reads.key(:calls, index)] || 0),
      spend: for(index <- 0..(@spans - 1), do: Spend.or_zero(sums[Reads.key(:spend, index)]))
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
  What the run `run_id` of `site_id` (nil: every site) spent: its calls, those with no full price,
  their tokens and their cost. One query, on the usage rows' `run_id` index.
  """
  @spec run(String.t() | nil, String.t(), map() | nil) ::
          %{
            calls: non_neg_integer(),
            unpriced_calls: non_neg_integer(),
            tokens: non_neg_integer(),
            cost: Decimal.t()
          }
  def run(site_id, run_id, actor) do
    sums =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(run_id == ^run_id)
      |> Ash.aggregate(
        [
          {:calls, :count},
          {:unpriced_calls, :count, query: unpriced()},
          {:tokens, :sum, field: :tokens},
          {:cost, :sum, field: :cost}
        ],
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    %{
      calls: sums[:calls] || 0,
      unpriced_calls: sums[:unpriced_calls] || 0,
      tokens: sums[:tokens] || 0,
      cost: Spend.or_zero(sums[:cost])
    }
  end

  defp unpriced, do: Ash.Query.filter(Usage, cost_from in [:none, :partial])

  @typedoc """
  What one step spent in a run, every try, round and branch of it added up: its model calls,
  those its price list prices only in part or not at all, the tool calls its agent made, the
  tokens it was asked (`tokens_in`, the cached ones too) and those of them read from a cache, the
  tokens it wrote, its cost, and its first calls (`calls`, oldest first, `more?` when there are
  others) without those of a coding agent, whose rows each stand for several.
  """
  @type step :: %{
          model_calls: non_neg_integer(),
          unpriced_calls: non_neg_integer(),
          tool_calls: non_neg_integer(),
          tokens_in: non_neg_integer(),
          cache_read: non_neg_integer(),
          tokens_out: non_neg_integer(),
          cost: Decimal.t(),
          calls: [Usage.t()],
          more?: boolean()
        }

  @doc """
  What the step `step_id` (of the type `type`) of `run` spent, with its first `limit` calls
  (`t:step/0`), as `actor` may read it. Two queries on the usage rows' `run_id` index, and one of
  the agent's turns for an `ai.agent` step.
  """
  @spec step(map(), String.t(), String.t() | nil, map() | nil, pos_integer()) ::
          {:ok, step()} | {:error, term()}
  def step(%{id: run_id, site_id: site_id}, step_id, type, actor, limit) do
    query =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(
        run_id == ^run_id and
          exists(StepRun, id == parent(step_run_id) and step_id == ^step_id)
      )

    with {:ok, sums} <- Ash.aggregate(query, step_sums(), Spend.as_system(site_id, actor)),
         {:ok, calls} <- query |> Ash.Query.filter(kind != :agent) |> first_calls(limit),
         {:ok, tool_calls} <- agent_calls(type, run_id, step_id, site_id, actor) do
      {:ok,
       sums
       |> Map.put(:tool_calls, sums.tool_calls + tool_calls)
       |> Map.merge(%{calls: Enum.take(calls, limit), more?: length(calls) > limit})}
    end
  end

  @doc """
  What the step `step_id` of the workflow `workflow_id` spends in a run, from the calls it made in
  the workflow's last 20 runs (a try in the sandbox that really called its model too): in how many
  of them it called (`runs`), what that cost (`spent`) and the calls with no known price
  (`unpriced`), the shape `MishkaAutomationWeb.Run.Costs.a_run/1` words as an average. nil when it
  never called, and for a person who may not read usage.
  """
  @spec usual(String.t() | nil, String.t(), String.t() | nil, map() | nil) :: map() | nil
  def usual(workflow_id, step_id, site_id, actor)
      when is_binary(workflow_id) and is_binary(site_id) do
    with true <- reads?(actor),
         {:ok, [_one | _more] = runs} <- last_runs(workflow_id, site_id, actor),
         {:ok, %{runs: count} = sums} when count > 0 <- step_usual(runs, step_id, site_id, actor) do
      %{"runs" => count, "spent" => to_string(sums.cost), "unpriced" => sums.unpriced}
    else
      _none_or_refused -> nil
    end
  end

  def usual(_workflow_id, _step_id, _site_id, _actor), do: nil

  @doc """
  What a run of the workflows made from the template `key` cost on `site_id`, from the last 20
  finished runs outside the sandbox of its 50 newest workflows: the shape
  `MishkaAutomationWeb.Run.Costs.a_run/1` words as an average. nil before one of them finished, on
  All sites, and for a person who may not read usage. Three queries at most.
  """
  @spec template_usual(String.t() | nil, String.t(), map() | nil) :: map() | nil
  def template_usual(site_id, key, actor) when is_binary(site_id) and is_binary(key) do
    with true <- reads?(actor),
         {:ok, [_one | _more] = workflows} <- made_from(key, site_id),
         {:ok, [_first | _rest] = runs} <- finished_runs(workflows, site_id, actor),
         {:ok, sums} <- runs_cost(runs, site_id, actor) do
      %{"runs" => length(runs), "spent" => to_string(sums.cost), "unpriced" => sums.unpriced}
    else
      _none_or_refused -> nil
    end
  end

  def template_usual(_site_id, _key, _actor), do: nil

  defp made_from(key, site_id) do
    Workflow
    |> Ash.Query.filter(template_key == ^key and listed)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(50)
    |> Ash.Query.select([:id])
    |> Ash.Query.unset(:load)
    |> Ash.read(tenant: site_id, authorize?: false, page: false)
  end

  defp finished_runs(workflows, site_id, actor) do
    ids = Enum.map(workflows, & &1.id)

    Run
    |> reader(site_id, actor)
    |> Ash.Query.filter(
      workflow_id in ^ids and state in [:succeeded, :failed] and sandbox == false
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(20)
    |> Ash.Query.select([:id])
    |> Ash.read(page: false)
  end

  defp runs_cost(runs, site_id, actor) do
    ids = Enum.map(runs, & &1.id)

    Usage
    |> reader(site_id, actor)
    |> Ash.Query.filter(run_id in ^ids)
    |> Ash.aggregate(
      [
        {:unpriced, :count, query: Ash.Query.filter(Usage, cost_from in [:none, :partial])},
        {:cost, :sum, field: :cost, default: Decimal.new(0)}
      ],
      Spend.as_system(site_id, actor)
    )
  end

  defp last_runs(workflow_id, site_id, actor) do
    Run
    |> reader(site_id, actor)
    |> Ash.Query.filter(workflow_id == ^workflow_id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(20)
    |> Ash.Query.select([:id])
    |> Ash.read(page: false)
  end

  defp step_usual(runs, step_id, site_id, actor) do
    ids = Enum.map(runs, & &1.id)

    Usage
    |> reader(site_id, actor)
    |> Ash.Query.filter(
      kind == :model and run_id in ^ids and
        exists(StepRun, id == parent(step_run_id) and step_id == ^step_id)
    )
    |> Ash.aggregate(
      [
        {:runs, :count, field: :run_id, uniq?: true},
        {:unpriced, :count, query: Ash.Query.filter(Usage, cost_from in [:none, :partial])},
        {:cost, :sum, field: :cost, default: Decimal.new(0)}
      ],
      Spend.as_system(site_id, actor)
    )
  end

  defp step_sums do
    zero = Decimal.new(0)
    model = Ash.Query.filter(Usage, kind == :model)

    [
      {:model_calls, :count, query: model},
      {:unpriced_calls, :count, query: unpriced()},
      {:tool_calls, :count, query: Ash.Query.filter(Usage, kind == :tool)},
      {:tokens_in, :sum,
       expr: Ash.Expr.expr(tokens_in + cache_read + cache_write), expr_type: :integer, default: 0},
      {:cache_read, :sum, field: :cache_read, default: 0},
      {:tokens_out, :sum, field: :tokens_out, default: 0},
      {:cost, :sum, field: :cost, default: zero}
    ]
  end

  defp first_calls(query, limit) do
    query
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.limit(limit + 1)
    |> Ash.read(page: false)
  end

  # An agent's tool calls are kept on its turns; those a person or a rule refused never ran.
  defp agent_calls("ai.agent", run_id, step_id, site_id, actor) do
    AgentTurn
    |> reader(site_id, actor)
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^step_id)
    |> Ash.Query.select([:calls])
    |> Ash.read()
    |> case do
      {:ok, turns} ->
        {:ok,
         turns
         |> Enum.flat_map(& &1.calls)
         |> Enum.count(&(&1["state"] in ["ran", "approved", "failed", "approved_failed"]))}

      {:error, error} ->
        {:error, error}
    end
  end

  defp agent_calls(_type, _run_id, _step_id, _site_id, _actor), do: {:ok, 0}

  @typedoc """
  The budget that stops a run first: its scope, period and cap, what is left of it for the run, and
  `stops_at`, what the run will have cost when it holds the run's next call: what the run cost
  with what is left of the budget, or the most the budget lets one run spend when that is less.
  """
  @type run_budget :: %{
          scope: atom(),
          period: :day | :month,
          cap: Decimal.t(),
          left: Decimal.t(),
          stops_at: Decimal.t()
        }

  @doc """
  The budget that stops `run` first (`t:run_budget/0`): of those its calls count against, the one
  with the least room left for it, whatever share of its cap is spent, its workflow loaded and
  its `cost` too; nil when no budget is set. Two queries; none for a person who may not read
  the run's site.
  """
  @spec run_budget(map(), map() | nil) :: {:ok, run_budget() | nil} | {:error, term()}
  def run_budget(%{site_id: site_id} = run, actor) do
    case Spend.shown?(site_id, actor) do
      true -> {:ok, run |> subject() |> Spend.applies() |> first_to_stop(run)}
      false -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  defp subject(run),
    do: %{
      site_id: run.site_id,
      workflow_id: run.workflow_id,
      project_id: run.workflow.project_id,
      person_id: if(run.started_by_kind == :person, do: run.started_by_id)
    }

  defp first_to_stop(budgets, run) do
    spent = Spend.spent(run.site_id, budgets)

    budgets
    |> Enum.map(&stop(&1, spent[&1.id], run.cost))
    |> Enum.min_by(& &1.stops_at, Decimal, fn -> nil end)
  end

  defp stop(budget, spent, cost) do
    left = budget.cap |> Decimal.sub(spent) |> Decimal.max(0)
    ends = [Decimal.add(cost, left) | List.wrap(budget.per_run)]

    budget
    |> Map.take([:scope, :period, :cap])
    |> Map.merge(%{left: left, stops_at: Enum.min(ends, Decimal)})
  end

  @doc """
  What `workflow` spent in the period of its own budget, with its calls no full price is known for
  (`unpriced_calls`), the budget, its cap and the share of the cap spent. The budget is its month
  one, else its day one (`period` is `:day`), else nil with the month's spend. What the whole month
  spent is in `month`, with what it will have spent at this pace (`projected`). Two queries; none
  for a person who may not read its site.
  """
  @spec workflow_month(map(), map() | nil) ::
          {:ok,
           %{
             spent: Decimal.t(),
             unpriced_calls: non_neg_integer(),
             month: %{
               spent: Decimal.t(),
               unpriced_calls: non_neg_integer(),
               projected: Decimal.t()
             },
             period: :day | :month,
             budget: Budget.t() | nil,
             cap: Decimal.t() | nil,
             pct: float()
           }}
          | {:error, term()}
  def workflow_month(%{id: id, site_id: site_id}, actor) do
    today = Spend.today(site_id)

    budgets =
      Budget
      |> reader(site_id, actor)
      |> Ash.Query.filter(scope == :workflow and scope_id == ^id)

    days =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(workflow_id == ^id)
      |> Ash.Query.filter(day >= ^Date.beginning_of_month(today) and day <= ^today)

    of_today = Ash.Query.filter(UsageDay, day == ^today)

    with {:ok, budgets} <- Ash.read(budgets),
         {:ok, sums} <-
           Ash.aggregate(
             days,
             [
               {:month, :sum, field: :cost, default: Decimal.new(0)},
               {:month_unpriced, :sum, field: :unpriced_calls, default: 0},
               {:day, :sum, field: :cost, query: of_today, default: Decimal.new(0)},
               {:day_unpriced, :sum, field: :unpriced_calls, query: of_today, default: 0}
             ],
             Spend.as_system(site_id, actor)
           ) do
      {:ok, budget_spend(own_budget(budgets), sums, today)}
    end
  end

  defp own_budget(budgets),
    do:
      Enum.find(budgets, &(&1.period == :month)) ||
        Enum.find(budgets, &(&1.period == :day))

  defp budget_spend(budget, sums, today) do
    cap = budget && budget.cap
    period = (budget && budget.period) || :month
    {spent, unpriced} = spent_in(period, sums)

    %{
      spent: spent,
      unpriced_calls: unpriced,
      month: %{
        spent: sums.month,
        unpriced_calls: sums.month_unpriced,
        projected: Spend.projection(sums.month, today)
      },
      period: period,
      budget: budget,
      cap: cap,
      pct: pct(spent, cap)
    }
  end

  defp spent_in(:day, sums), do: {sums.day, sums.day_unpriced}
  defp spent_in(:month, sums), do: {sums.month, sums.month_unpriced}

  @typedoc """
  One model provider's numbers (the Provider page's tiles): what its models spent this month,
  Knowledge's embeds, reranks and recordings among them (its monthly cap counts both), and
  what every model of the site spent, each with its calls no full price is known for, its calls today and every model's, its cache reads and the
  input tokens they are a share of, both this month, and its refused calls of the last 7 days.
  """
  @type provider :: %{
          spent: Decimal.t(),
          unpriced_calls: non_neg_integer(),
          all_spent: Decimal.t(),
          all_unpriced: non_neg_integer(),
          calls: non_neg_integer(),
          all_calls: non_neg_integer(),
          cache_read: non_neg_integer(),
          input: non_neg_integer(),
          refused: non_neg_integer()
        }

  @typedoc """
  A model provider whose calls are counted: its row's `id`, its `kind` and what of the calls that name
  no provider are its own (`own/3`).
  """
  @type own :: %{id: String.t(), kind: String.t(), models: :every | [String.t()]}

  @doc """
  The provider `row_id` of the kind `of_kind` on `site_id` as its calls are counted (`provider/4`,
  `job_calls/5`, `model_calls/5`). A usage row names its provider by the row's id, so two servers with
  the same model never share a number. A sample or an older row names only the kind: `:every` such call
  is the provider's when it is the site's only one of that kind, else the calls to its models
  `model_ids`. One count.
  """
  @spec own(
          String.t() | nil,
          %{
            required(:id) => String.t(),
            required(:kind) => String.t(),
            optional(atom()) => term()
          },
          [String.t()]
        ) :: own()
  def own(nil, %{id: id, kind: of_kind}, model_ids),
    do: %{id: id, kind: of_kind, models: model_ids}

  def own(site_id, %{id: id, kind: of_kind}, model_ids) do
    ModelProvider
    |> Ash.Query.filter(kind == ^of_kind)
    |> Ash.count!(authorize?: false, tenant: site_id)
    |> case do
      1 -> %{id: id, kind: of_kind, models: :every}
      _many -> %{id: id, kind: of_kind, models: model_ids}
    end
  end

  @doc """
  The numbers of one model provider of `site_id` (`t:provider/0`), its `own` calls (`own/3`). Two
  queries: the month's
  day lines (the spend, today's calls and the cache, with every model's beside them) and the
  usage rows of the last 7 days (the refusals, on the `(site_id, inserted_at)` index).
  """
  @spec provider(String.t() | nil, own(), map() | nil, DateTime.t()) :: provider()
  def provider(site_id, own, actor, now \\ DateTime.utc_now()) do
    today = Spend.today(site_id, now)
    %Date.Range{first: first, last: last} = Spend.days(site_id, {:month, today})

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(kind in [:model, :knowledge, :eval] and day >= ^first and day <= ^last)
      |> Ash.aggregate(provider_sums(own, today), Spend.as_system(site_id, actor))
      |> Reads.counted()

    week =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(
        inserted_at >= ^DateTime.add(now, -7, :day) and kind == :model and refused
      )
      |> of_provider(own)
      |> Ash.aggregate([{:refused, :count}], Spend.as_system(site_id, actor))
      |> Reads.counted()

    counted = &(Map.get(sums, &1) || 0)

    %{
      spent: Spend.or_zero(sums[:spent]),
      unpriced_calls: counted.(:unpriced_calls),
      all_spent: Spend.or_zero(sums[:all_spent]),
      all_unpriced: counted.(:all_unpriced),
      calls: counted.(:calls),
      all_calls: counted.(:all_calls),
      cache_read: counted.(:cache_read),
      input: counted.(:tokens_in) + counted.(:cache_read) + counted.(:cache_write),
      refused: Map.get(week, :refused) || 0
    }
  end

  defp provider_sums(own, today) do
    mine = of_provider(UsageDay, own)
    mine_today = Ash.Query.filter(mine, day == ^today)
    answers = Ash.Query.filter(mine, kind == :model)

    [
      {:all_spent, :sum, field: :cost},
      {:all_unpriced, :sum, field: :unpriced_calls},
      {:all_calls, :sum, field: :calls, query: Ash.Query.filter(UsageDay, day == ^today)},
      {:spent, :sum, field: :cost, query: mine},
      {:unpriced_calls, :sum, field: :unpriced_calls, query: mine},
      {:calls, :sum, field: :calls, query: mine_today},
      {:tokens_in, :sum, field: :tokens_in, query: answers},
      {:cache_read, :sum, field: :cache_read, query: answers},
      {:cache_write, :sum, field: :cache_write, query: answers}
    ]
  end

  defp of_provider(query, %{id: id, kind: of_kind, models: :every}),
    do:
      Ash.Query.filter(
        query,
        provider_id == ^id or (is_nil(provider_id) and provider == ^of_kind)
      )

  defp of_provider(query, %{id: id, kind: of_kind, models: model_ids}),
    do:
      Ash.Query.filter(
        query,
        provider_id == ^id or
          (is_nil(provider_id) and provider == ^of_kind and model in ^model_ids)
      )

  @doc """
  The calls of today on `site_id` of each job of `jobs` (their keys) to a provider, its `own` calls
  (`own/3`), by job key: one query of the usage rows of the last day (a day line does not keep the job), on the
  `(site_id, inserted_at)` index.
  """
  @spec job_calls(String.t() | nil, own(), [String.t()], map() | nil, DateTime.t()) ::
          %{String.t() => non_neg_integer()}
  def job_calls(site_id, own, jobs, actor, now \\ DateTime.utc_now())
  def job_calls(_site_id, _own, [], _actor, _now), do: %{}

  def job_calls(site_id, own, jobs, actor, now) do
    today = Spend.today(site_id, now)

    sums =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(
        inserted_at >= ^DateTime.add(now, -26, :hour) and day == ^today and kind == :model
      )
      |> of_provider(own)
      |> Ash.aggregate(
        jobs
        |> Enum.with_index()
        |> Enum.map(fn {key, index} ->
          {Reads.key(:job, index), :count, query: Ash.Query.filter(Usage, job == ^key)}
        end),
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    jobs
    |> Enum.with_index()
    |> Map.new(fn {job, index} -> {job, sums[Reads.key(:job, index)] || 0} end)
  end

  @doc """
  The calls of today on `site_id` of each model of `model_ids` of a provider, its `own` calls (`own/3`),
  by model id (the Provider page's Models tab): one query of today's day lines.
  """
  @spec model_calls(String.t() | nil, own(), [String.t()], map() | nil, DateTime.t()) ::
          %{String.t() => non_neg_integer()}
  def model_calls(site_id, own, model_ids, actor, now \\ DateTime.utc_now())
  def model_calls(_site_id, _own, [], _actor, _now), do: %{}

  def model_calls(site_id, own, model_ids, actor, now) do
    today = Spend.today(site_id, now)
    ids = Enum.with_index(model_ids)

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(kind == :model and day == ^today)
      |> of_provider(own)
      |> Ash.aggregate(
        Enum.map(ids, fn {id, index} ->
          {Reads.key(:model, index), :sum,
           field: :calls, query: Ash.Query.filter(UsageDay, model == ^id)}
        end),
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    Map.new(ids, fn {id, index} -> {id, sums[Reads.key(:model, index)] || 0} end)
  end

  @doc """
  The model calls of today (the site's day) of each of `providers` (`t:own/0`, all of
  `site_id`'s, their models by the provider's own id), by `id`, told apart as `own/3` does. One query on
  the day lines, none for no provider.
  """
  @spec provider_calls(String.t() | nil, [map()], map() | nil, DateTime.t()) :: %{
          String.t() => non_neg_integer()
        }
  def provider_calls(site_id, providers, actor, now \\ DateTime.utc_now())
  def provider_calls(_site_id, [], _actor, _now), do: %{}

  def provider_calls(site_id, providers, actor, now) do
    today = Spend.today(site_id, now)
    of_kind = Enum.frequencies_by(providers, & &1.kind)
    indexed = Enum.with_index(providers)

    sums =
      UsageDay
      |> reader(site_id, actor)
      |> Ash.Query.filter(kind == :model and day == ^today)
      |> Ash.aggregate(
        Enum.map(indexed, fn {%{kind: kind} = provider, index} ->
          own = if of_kind[kind] == 1, do: %{provider | models: :every}, else: provider
          {Reads.key(:provider, index), :sum, field: :calls, query: of_provider(UsageDay, own)}
        end),
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    Map.new(indexed, fn {%{id: id}, index} -> {id, sums[Reads.key(:provider, index)] || 0} end)
  end

  @doc """
  Today's model calls by kind of provider (`kinds`, the keys of the providers' plugins), every site's counted
  together: a master on All sites. One query on the day lines, none for no kind.
  """
  @spec kind_calls([String.t()], map(), DateTime.t()) :: %{String.t() => non_neg_integer()}
  def kind_calls(kinds, master, now \\ DateTime.utc_now())
  def kind_calls([], _master, _now), do: %{}

  def kind_calls(kinds, master, now) do
    indexed = Enum.with_index(kinds)
    today = Spend.today(nil, now)

    sums =
      UsageDay
      |> reader(nil, master)
      |> Ash.Query.filter(kind == :model and day == ^today)
      |> Ash.aggregate(
        Enum.map(indexed, fn {key, index} ->
          of_kind = Ash.Query.filter(UsageDay, provider == ^key)
          {Reads.key(:provider, index), :sum, field: :calls, query: of_kind}
        end),
        Spend.as_system(nil, master)
      )
      |> Reads.counted()

    Map.new(indexed, fn {key, index} -> {key, sums[Reads.key(:provider, index)] || 0} end)
  end

  @typedoc """
  The numbers of Settings' Models and providers part: each job's calls today (by job key), the
  model calls of the last 7 days, the input tokens read from the cache and every input token of
  them, the refused calls, how many calls used their job's fallback, and the refused calls of
  each job (by job key).
  """
  @type models :: %{
          job_calls: %{String.t() => non_neg_integer()},
          calls: non_neg_integer(),
          cache_read: non_neg_integer(),
          input: non_neg_integer(),
          refused: non_neg_integer(),
          fell_back: non_neg_integer(),
          refused_jobs: %{String.t() => non_neg_integer()}
        }

  @doc """
  The numbers of Settings' Models and providers part of `site_id` for the jobs `jobs` (their
  keys), `t:models/0`: one query of the model calls of the last 7 days, on the usage rows'
  `(site_id, inserted_at)` index, today's counted on the site's day.
  """
  @spec models(String.t() | nil, [String.t()], map() | nil, DateTime.t()) :: models()
  def models(site_id, jobs, actor, now \\ DateTime.utc_now()) do
    today = Spend.today(site_id, now)
    keys = Enum.with_index(jobs)
    refused = Ash.Query.filter(Usage, refused)

    sums =
      Usage
      |> reader(site_id, actor)
      |> Ash.Query.filter(inserted_at >= ^DateTime.add(now, -7, :day) and kind == :model)
      |> Ash.aggregate(
        [
          {:calls, :count},
          {:cache_read, :sum, field: :cache_read},
          {:tokens_in, :sum, field: :tokens_in},
          {:cache_write, :sum, field: :cache_write},
          {:refused, :count, query: refused},
          {:fell_back, :count, query: Ash.Query.filter(Usage, fell_back)}
        ] ++
          Enum.flat_map(keys, fn {key, index} ->
            [
              {Reads.key(:today, index), :count,
               query: Ash.Query.filter(Usage, job == ^key and day == ^today)},
              {Reads.key(:refused, index), :count, query: Ash.Query.filter(refused, job == ^key)}
            ]
          end),
        Spend.as_system(site_id, actor)
      )
      |> Reads.counted()

    counted = &(Map.get(sums, &1) || 0)

    %{
      job_calls: Map.new(keys, fn {key, index} -> {key, counted.(Reads.key(:today, index))} end),
      calls: counted.(:calls),
      cache_read: counted.(:cache_read),
      input: counted.(:tokens_in) + counted.(:cache_read) + counted.(:cache_write),
      refused: counted.(:refused),
      fell_back: counted.(:fell_back),
      refused_jobs:
        Map.new(keys, fn {key, index} -> {key, counted.(Reads.key(:refused, index))} end)
    }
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
    |> held(Spend.shown?(site_id, actor))
  end

  defp action(nil), do: :every_site
  defp action(_site_id), do: :read

  defp held(query, true), do: query
  defp held(query, false), do: Ash.Query.add_error(query, Ash.Error.Forbidden.exception([]))
end
