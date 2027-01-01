# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend do
  @moduledoc """
  What every model, tool and agent call cost, and the caps on it (#257): the one writer of
  `MishkaAutomation.Usage` and the reads the budgets need (`MishkaAutomation.Budget`,
  `MishkaAutomation.UsageDay`). The budget gate (#258) and the pages of Trust and budgets,
  People, One person, Overview and One run (#267, #268, #266) read through it.

    * `record/1` keeps one call that spent, once by its key: its cost, from the provider's own
      number or the model's price list; its day, the site's. Two queries, in one transaction:
      the row's insert and its day line's upsert; no read. A call written again by its key
      writes nothing and tells nothing.
    * `spent/3` is what a scope spent in a period: one read of the day lines, whatever the
      period holds; `spent/2` is what each of a call's budgets spent in its own period, in one
      read too (the budget gate's, `MishkaAutomation.Spend.Gate`).
    * `state/2` is where a budget stands (`MishkaAutomation.Spend.State`): On track, Near limit
      or Held.
    * `projection/2` is what the month will have spent at its pace so far
      (`MishkaAutomation.Spend.Projection`).
    * `applies/2` is every budget a call counts against: the site's, its project's, its
      workflow's, its team's and its person's, for the day and the month, in one read.

  The reads run as the system on the site they are given: the gate and the pages that call them
  have already checked who reads.

  ## Events

    * `"automation:spend:recorded"` (`MishkaAutomation.Events.spend_recorded/0`): a plugin hears
      each usage row once it is kept, `%{usage: usage, site_id: site_id}`, for a bill or an
      alert. It runs in the caller's process, after the write: a plugin that does slow work hands
      it to its own process, so a step never waits on it.
    * The core's resource events of `MishkaAutomation.Budget`.

  ## Telemetry

    * `[:mishka_cms, :automation_spend, :recorded]` once a usage row is kept, with the
      measurements `:cost` (US dollars, a float), `:tokens_in` and `:tokens_out`, and the
      metadata `:site_id`, `:usage_id`, `:kind`, `:provider`, `:model`, `:workflow_id`,
      `:run_id` and `:cost_from`.

  ## Real time

  Each kept row is broadcast on `automation:<site_id>:spend` (`MishkaAutomation.Topics.spend/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.{Budget, Events, Usage, UsageDay}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Spend.{Prices, Projection, State}
  alias MishkaCmsCore.Accounts.Helper
  alias MishkaInstaller.Event.Hook

  @recorded [:mishka_cms, :automation_spend, :recorded]
  @engine %{private: %{ash_oban?: true}}
  @million Decimal.new(1_000_000)
  @priced [
    tokens_in: :input,
    tokens_out: :output,
    cache_read: :cache_read,
    cache_write: :cache_write,
    cache_write_hour: :cache_write_hour,
    reasoning: :reasoning
  ]
  # What a maker lists for writing into its cache for an hour.
  @hour "token.cache_write.1h"
  @sums for index <- 0..9, do: :"budget_#{index}"
  @scoped [
    project: :project_id,
    workflow: :workflow_id,
    team: :team_id,
    person: :person_id
  ]

  @typedoc "What a budget or a sum is for: the whole site, or one project, workflow, team or person."
  @type scope :: :site | {:project | :workflow | :team | :person, String.t()}

  @typedoc """
  A period: the site's `:day` or `:month` of today, the day or the month of a given date
  (`{:month, ~D[2026-11-12]}`), or any range of days.
  """
  @type period :: :day | :month | {:day | :month, Date.t()} | Date.Range.t()

  @doc """
  Whether `actor` may be shown the money of `site_id` (nil: every site's): a master any one or
  all, anyone else only their own. The reads of the pages run as the system, so this is asked
  before any query.
  """
  @spec shown?(String.t() | nil, map() | nil) :: boolean()
  def shown?(site_id, actor), do: Helper.master_user?(actor) or own_site?(site_id, actor)

  defp own_site?(site_id, %{site_id: site_id}) when is_binary(site_id), do: true
  defp own_site?(_site_id, _actor), do: false

  @doc "The options of a read of `site_id` made as the system, for `actor`."
  @spec as_system(String.t() | nil, map() | nil) :: keyword()
  def as_system(site_id, actor), do: [tenant: site_id, actor: actor, authorize?: false]

  @doc "A sum as a `Decimal`, zero for none."
  @spec or_zero(Decimal.t() | integer() | nil) :: Decimal.t()
  def or_zero(%Decimal{} = value), do: value
  def or_zero(nil), do: Decimal.new(0)
  def or_zero(value) when is_integer(value), do: Decimal.new(value)

  @doc "The telemetry event of a usage row kept, see the moduledoc."
  @spec recorded_event() :: [atom()]
  def recorded_event, do: @recorded

  @doc """
  The key of one call of a step: `run:step:visit:attempt:turn:call`, what `record/1` writes a
  call once by. `scope` is the run's id, or a branch's scope (`<run>:g<gate visit>:<branch key>`,
  `MishkaAutomation.Engine.Piece.scope/1`), so two items of a group never share a key; `attempt`
  the step's try (a retry is a new try, whose calls the provider bills again); `turn` the turn
  inside the step (0 for a step of one call), `call` the call inside the turn. A crashed try
  that runs again is the same attempt, so its calls keep the keys they had and count once.
  """
  @spec key(
          String.t(),
          String.t(),
          pos_integer(),
          pos_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) :: String.t()
  def key(scope, step_id, visit, attempt, turn, call),
    do: Enum.join([scope, step_id, visit, attempt, turn, call], ":")

  @doc """
  A short digest of `parts` (texts, or the ids of what one call works on), for the end of a key:
  the same parts in the same order always answer the same one, and `["a", "b"]` another
  than `["ab"]`.
  """
  @spec digest([String.t()]) :: String.t()
  def digest(parts) do
    :sha256
    |> :crypto.hash(Enum.intersperse(parts, <<0>>))
    |> binary_part(0, 12)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Keeps one call that spent (`MishkaAutomation.Usage`), once by its `:key`; see the moduledoc.

  `attrs` holds the site (`:site_id`), the key, the `:kind` (`:model`, `:knowledge`, `:tool`, `:agent`, `:eval`)
  and what the usage row names: the run, step run, turn, workflow, project, who started the run, the
  person it counts against (who started it, when a person did and none is given), the bot and
  team, the provider, model, job, tool and MCP server, the tokens, `fell_back` and `refused`.

  `:cost` is the provider's own number, in US dollars (`cost_from: :provider`); a cost that is
  not a number is refused like a negative one, `{:error, error}`. Without one the cost is the
  tokens at the model's prices in `llm_db`, as refreshed since
  (`MishkaAutomation.Spend.Prices`; `:price_list`, by `{provider, model}` or a model id
  that names its provider). When the list has no price for a kind of token the call used (a
  cache read or write), the kinds it prices are counted and the row says the rest were not
  (`:partial`), so a budget never counts such a call as free; a model the list does not know
  costs 0 (`:none`). `cut: true` says the call was ended before it answered: its tokens are only those
  the provider had reported, so their cost is the least it was (`:partial`), and with none reported
  its cost is not known (`:none`). `:day` defaults to the site's today (`today/2`); `:at` names another
  moment. `:prices`, by `:input`, `:output` and the others, are taken in place of the list's, when a person named them.
  `:cache_write_hour` says how many of the `:cache_write` tokens are kept for an hour, which some makers
  take more for.

  Answers `{:ok, usage}` for a row kept now, `{:ok, :duplicate}` for a key already kept (nothing
  written, nothing told), or `{:error, error}`.
  """
  @spec record(map() | keyword()) :: {:ok, Usage.t() | :duplicate} | {:error, term()}
  def record(attrs) do
    attrs = Map.new(attrs)
    site_id = Map.fetch!(attrs, :site_id)

    Usage
    |> Ash.Changeset.for_create(:record, row(attrs, site_id),
      tenant: site_id,
      context: @engine
    )
    |> Ash.create()
    |> case do
      {:ok, usage} -> kept(usage, Ash.Resource.get_metadata(usage, :upsert_action))
      {:error, error} -> {:error, error}
    end
  end

  defp row(attrs, site_id) do
    {cost, cost_from} = attrs |> cost() |> cut(attrs[:cut])

    attrs
    |> Map.drop([:site_id, :at, :cost, :cost_from, :cut, :cache_write_hour, :prices])
    |> Map.put_new_lazy(:day, fn -> today(site_id, Map.get(attrs, :at, DateTime.utc_now())) end)
    |> Map.put_new_lazy(:person_id, fn -> starter(attrs) end)
    |> Map.merge(%{cost: cost, cost_from: cost_from})
  end

  # A trial of an eval suite is the site's own, whoever asked for it.
  defp starter(%{kind: :eval}), do: nil
  defp starter(%{started_by_kind: :person, started_by_id: id}), do: id
  defp starter(_attrs), do: nil

  defp kept(_usage, :update), do: {:ok, :duplicate}

  defp kept(usage, _inserted) do
    :telemetry.execute(
      @recorded,
      %{
        cost: Decimal.to_float(usage.cost),
        tokens_in: usage.tokens_in,
        tokens_out: usage.tokens_out
      },
      %{
        site_id: usage.site_id,
        usage_id: usage.id,
        kind: usage.kind,
        provider: usage.provider,
        model: usage.model,
        workflow_id: usage.workflow_id,
        run_id: usage.run_id,
        cost_from: usage.cost_from
      }
    )

    Hook.call(Events.spend_recorded(), %{usage: usage, site_id: usage.site_id})
    {:ok, usage}
  end

  @doc """
  What a call of the cost `cost` and `cost_from` is known to have cost, in US dollars: nil for one
  no price is known for, whose row keeps 0, so nobody reads it as free.
  """
  @spec known(Decimal.t(), atom()) :: float() | nil
  def known(cost, cost_from) do
    case cost_from in [:none, :partial] and not Decimal.gt?(cost, 0) do
      true -> nil
      false -> Decimal.to_float(cost)
    end
  end

  @doc "What the tokens of `attrs` cost by the price list, as `record/1` prices them; zero for a model it does not know. `:prices` stand in place of the list's. No query."
  @spec price(map()) :: Decimal.t()
  def price(attrs), do: attrs |> Map.drop([:cost]) |> cost() |> elem(0)

  @doc "Whether the price list knows what the model `model` of the provider `provider` costs. No query."
  @spec priced?(String.t(), String.t()) :: boolean()
  def priced?(provider, model), do: prices(%{provider: provider, model: model}) != :error

  @doc false
  def first_write?(%{data: usage}),
    do: Ash.Resource.get_metadata(usage, :upsert_action) != :update

  ## The cost

  defp cost(%{cost: cost} = attrs) when not is_nil(cost),
    do: {decimal(cost), Map.get(attrs, :cost_from, :provider)}

  defp cost(attrs) do
    case prices(attrs) do
      {:ok, prices} -> priced(attrs, prices)
      :error -> {Decimal.new(0), :none}
    end
  end

  # Of a call that was cut only what the provider had reported is known.
  defp cut(known, cut) when cut in [nil, false], do: known

  defp cut({cost, _from}, true),
    do: {cost, if(is_struct(cost, Decimal) and Decimal.gt?(cost, 0), do: :partial, else: :none)}

  defp prices(%{prices: %{} = prices}), do: {:ok, prices}

  defp prices(%{provider: provider, model: model}) when is_binary(provider) and is_binary(model),
    do: listed(LLMDB.model({provider, model}))

  defp prices(%{model: model}) when is_binary(model), do: listed(LLMDB.model(model))
  defp prices(_attrs), do: :error

  defp listed({:ok, model}) do
    case Prices.listed(model) do
      %{cost: %{} = cost} = model -> {:ok, Map.put(cost, :cache_write_hour, for_an_hour(model))}
      _no_price -> :error
    end
  end

  defp listed(_unknown), do: :error

  # A maker without a price for the hour takes the one it has.
  defp for_an_hour(%{cost: cost, pricing: %{components: [_one | _more] = parts}}) do
    case Enum.find(parts, &(&1.id == @hour)) do
      %{multiplier: times} when is_number(times) and is_number(cost.input) ->
        Decimal.mult(decimal(cost.input), decimal(times))

      %{rate: rate} when is_number(rate) ->
        rate

      _none ->
        cost[:cache_write]
    end
  end

  defp for_an_hour(%{cost: cost}), do: cost[:cache_write]

  defp priced(%{cache_write_hour: hour, cache_write: all} = attrs, prices) when hour > 0,
    do: attrs |> Map.merge(%{cache_write: max(all - hour, 0)}) |> sum(prices)

  defp priced(attrs, prices), do: sum(attrs, prices)

  defp sum(attrs, prices) do
    Enum.reduce(@priced, {Decimal.new(0), :price_list}, fn {tokens, price}, {sum, from} ->
      case {Map.get(attrs, tokens, 0), prices[price]} do
        {0, _any} -> {sum, from}
        {_used, nil} when price == :reasoning -> {sum, from}
        {_used, nil} -> {sum, :partial}
        {used, per_million} -> {Decimal.add(sum, at(used, per_million)), from}
      end
    end)
  end

  defp at(tokens, per_million),
    do: tokens |> Decimal.new() |> Decimal.mult(decimal(per_million)) |> Decimal.div(@million)

  defp decimal(%Decimal{} = value), do: value
  defp decimal(value) when is_integer(value), do: Decimal.new(value)
  defp decimal(value) when is_float(value), do: Decimal.from_float(value)

  defp decimal(value) when is_binary(value) do
    case Decimal.parse(value) do
      {%Decimal{} = parsed, ""} -> parsed
      _not_a_number -> value
    end
  end

  defp decimal(value), do: value

  @doc """
  What `llm_db`, with the prices refreshed since (`MishkaAutomation.Spend.Prices`), lists for the ReqLLM model `spec` (a `"provider:id"` string or a map, as a
  provider plugin's `spec/2` gives it): `cost`, its prices in US dollars a million tokens (each a
  `Decimal`: `:input`, `:output`, `:cache_read`, `:cache_write`…), and `limits` (`:output`, the
  most tokens an answer may hold, `:context`); both empty for a model it does not know and for no spec (nil). A spec
  given as a map carries neither, so the catalog's row of its provider and id is read. No query.
  The budget gate's worst case and a call's own cost read the same prices through it.
  """
  @spec listing(term()) :: %{cost: %{atom() => Decimal.t()}, limits: map()}
  def listing(nil), do: listing(%{}, nil)

  def listing(spec) do
    case ReqLLM.model(spec) do
      {:ok, %{cost: %{}} = model} -> listing(Prices.listed(model).cost, model.limits)
      {:ok, %{provider: provider, id: id}} -> provider |> LLMDB.model(id) |> catalog()
      _unknown -> listing(%{}, nil)
    end
  end

  defp catalog({:ok, model}), do: listing(Prices.listed(model).cost || %{}, model.limits)
  defp catalog(_unlisted), do: listing(%{}, nil)

  defp listing(cost, limits),
    do: %{
      cost: for({kind, price} <- cost, is_number(price), into: %{}, do: {kind, decimal(price)}),
      limits: limits || %{}
    }

  ## The day

  @doc """
  The site's day at `at` (now by default), in the site's time zone
  (`MishkaAutomation.SiteClock`): the day a call's spend is counted on and a day's budget
  ends at its midnight. No query: the zone is read from memory.
  """
  @spec today(String.t() | nil, DateTime.t()) :: Date.t()
  def today(site_id, at \\ DateTime.utc_now()), do: SiteClock.today(site_id, at)

  ## The reads

  @doc """
  What `scope` spent on `site_id` in `period`, in US dollars: one read of the day lines
  (`MishkaAutomation.UsageDay`), whatever the period holds.

      Spend.spent(site_id, :site, :month)
      Spend.spent(site_id, {:workflow, workflow_id}, :day)
      Spend.spent(site_id, {:person, person_id}, {:month, ~D[2026-11-12]})
  """
  @spec spent(String.t(), scope(), period()) :: Decimal.t()
  def spent(site_id, scope, period) do
    %Date.Range{first: first, last: last} = days(site_id, period)

    UsageDay
    |> Ash.Query.filter(day >= ^first and day <= ^last)
    |> of_scope(scope)
    |> Ash.aggregate!({:sum, :sum, field: :cost}, tenant: site_id, authorize?: false)
    |> case do
      %{sum: nil} -> Decimal.new(0)
      %{sum: sum} -> sum
    end
  end

  @doc """
  What `scope` spent on `site_id` in `period` with its calls and tokens: `%{spent:, calls:,
  unpriced_calls:, tokens_in:, tokens_out:}`. One read of the day lines.
  """
  @spec totals(String.t(), scope(), period()) :: map()
  def totals(site_id, scope, period) do
    %Date.Range{first: first, last: last} = days(site_id, period)
    counts = [:calls, :unpriced_calls, :tokens_in, :tokens_out]

    sums =
      UsageDay
      |> Ash.Query.filter(day >= ^first and day <= ^last)
      |> of_scope(scope)
      |> Ash.aggregate!(
        [{:spent, :sum, field: :cost} | Enum.map(counts, &{&1, :sum, field: &1})],
        tenant: site_id,
        authorize?: false
      )

    for name <- counts, into: %{spent: or_zero(sums.spent)}, do: {name, sums[name] || 0}
  end

  @doc """
  What each of `budgets` (of `site_id`, as `applies/2` answers them) spent in its own period, the
  site's today for a day's and its month for a month's: `%{budget_id => dollars}`, in one read of
  the day lines of the month, one sum for each budget. No query for no budget. A call counts
  against at most ten budgets (five scopes, two periods), so `budgets` holds at most ten.
  """
  @spec spent(String.t(), [Budget.t()]) :: %{String.t() => Decimal.t()}
  def spent(_site_id, []), do: %{}

  def spent(site_id, budgets) when length(budgets) <= length(@sums) do
    today = today(site_id)
    %Date.Range{first: first, last: last} = days(site_id, {:month, today})
    named = Enum.zip(@sums, budgets)

    UsageDay
    |> Ash.Query.filter(day >= ^first and day <= ^last)
    |> Ash.aggregate!(Enum.map(named, &summed(&1, today)), tenant: site_id, authorize?: false)
    |> then(fn sums -> Map.new(named, fn {name, budget} -> {budget.id, sums[name]} end) end)
  end

  @doc """
  What the model providers `ids` of `site_id` (at most ten) spent this month, by id: one read of the
  month's day lines, one sum each.
  """
  @spec spent_by_providers(String.t(), [String.t()]) :: %{String.t() => Decimal.t()}
  def spent_by_providers(site_id, ids) when length(ids) <= length(@sums) do
    %Date.Range{first: first, last: last} = days(site_id, :month)
    named = Enum.zip(@sums, ids)

    sums =
      Enum.map(named, fn {name, id} ->
        {name, :sum,
         expr: Ash.Expr.expr(if(provider_id == ^id, do: cost, else: 0)),
         expr_type: :decimal,
         default: Decimal.new(0)}
      end)

    UsageDay
    |> Ash.Query.filter(day >= ^first and day <= ^last and provider_id in ^ids)
    |> Ash.aggregate!(sums, tenant: site_id, authorize?: false)
    |> then(fn sums -> Map.new(named, fn {name, id} -> {id, sums[name]} end) end)
  end

  @doc "What the run `run_id` of `site_id` spent so far, in US dollars: one sum of its usage rows."
  @spec spent_by_run(String.t(), String.t()) :: Decimal.t()
  def spent_by_run(site_id, run_id) do
    Usage
    |> Ash.Query.filter(run_id == ^run_id)
    |> Ash.aggregate!({:sum, :sum, field: :cost}, tenant: site_id, authorize?: false)
    |> Map.fetch!(:sum)
    |> Kernel.||(Decimal.new(0))
  end

  @doc """
  What the steps of each of the groups `keys` (at most ten) cost in the run `run_id` of `site_id`,
  by key: one read of the run's usage rows, one sum each.
  """
  @spec spent_by_groups(String.t(), String.t(), [String.t()]) :: %{String.t() => Decimal.t()}
  def spent_by_groups(site_id, run_id, keys) when length(keys) <= length(@sums) do
    named = Enum.zip(@sums, keys)

    sums =
      Enum.map(named, fn {name, key} ->
        {name, :sum,
         expr: Ash.Expr.expr(if(^key in groups, do: cost, else: 0)),
         expr_type: :decimal,
         default: Decimal.new(0)}
      end)

    Usage
    |> Ash.Query.filter(run_id == ^run_id)
    |> Ash.aggregate!(sums, tenant: site_id, authorize?: false)
    |> then(fn sums -> Map.new(named, fn {name, key} -> {key, sums[name]} end) end)
  end

  defp summed({name, %{period: period} = budget}, today) do
    %Date.Range{first: first, last: last} = days(nil, {period, today})

    {name, :sum,
     expr: of_budget(budget, first, last), expr_type: :decimal, default: Decimal.new(0)}
  end

  defp of_budget(%{scope: :site}, first, last),
    do: Ash.Expr.expr(if(day >= ^first and day <= ^last, do: cost, else: 0))

  defp of_budget(%{scope: scope, scope_id: id}, first, last) do
    field = Keyword.fetch!(@scoped, scope)

    Ash.Expr.expr(
      if(day >= ^first and day <= ^last and ^Ash.Expr.ref(field) == ^id, do: cost, else: 0)
    )
  end

  defp of_scope(query, :site), do: query

  defp of_scope(query, {scope, id}),
    do: Ash.Query.do_filter(query, [{Keyword.fetch!(@scoped, scope), id}])

  @doc """
  The days of `period` on `site_id`: the site's today, or the whole month of it, or the day or
  month of a given date, or a range as it is.
  """
  @spec days(String.t() | nil, period()) :: Date.Range.t()
  def days(_site_id, %Date.Range{} = range), do: range
  def days(_site_id, {:day, %Date{} = day}), do: Date.range(day, day)

  def days(_site_id, {:month, %Date{} = day}),
    do: Date.range(Date.beginning_of_month(day), Date.end_of_month(day))

  def days(site_id, period) when period in [:day, :month],
    do: days(site_id, {period, today(site_id)})

  @doc "The first moment after `period` on the clock of `site_id`, in UTC: when what it holds goes on."
  @spec ends_at(String.t() | nil, period()) :: DateTime.t()
  def ends_at(site_id, period) do
    %Date.Range{last: last} = days(site_id, period)
    last |> Date.add(1) |> SiteClock.starts_at(SiteClock.zone(site_id))
  end

  @doc """
  Where `budget` stands once `spent` is spent: `:on_track`, `:near_limit` or `:held`
  (`MishkaAutomation.Spend.State`). One that stopped a call in its period (`held_told_for`) is held
  though a little of its cap is left. No query.
  """
  @spec state(Budget.t() | map(), Decimal.t()) :: State.t()
  def state(budget, spent) do
    case stopped_a_call?(budget) do
      true -> :held
      false -> State.of(budget, spent)
    end
  end

  # The gate marks the period it first stopped a call in (`Budget :told`): what is left of the cap
  # was too little for a call, so the budget is held though not all of it is spent.
  defp stopped_a_call?(%{held_told_for: %Date{} = day, period: period, site_id: site_id}),
    do: days(site_id, period).first == day

  defp stopped_a_call?(_budget), do: false

  @doc "What a month will have spent by its end at the pace of `spent` until `today`."
  @spec projection(Decimal.t(), Date.t()) :: Decimal.t()
  def projection(spent, today), do: Projection.of(spent, today)

  @doc """
  Every budget a call counts against, in one read: the site's, and those of the project,
  workflow, team and person `subject` names (`:site_id`, `:project_id`, `:workflow_id`,
  `:team_id`, `:person_id`; a usage row or a map of a run's), for the day and the month.

  With `lock: true`, inside a transaction, the budgets stay locked until it ends (`FOR NO KEY
  UPDATE`, always in the order of their ids, so two callers never wait on each other): the
  budget gate decides one call of a budget at a time.
  """
  @spec applies(map(), keyword()) :: [Budget.t()]
  def applies(%{site_id: site_id} = subject, opts \\ []) do
    subject
    |> counted()
    |> locked(Keyword.get(opts, :lock, false))
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
  end

  @doc """
  The budgets `subject` counts against (`applies/2`), each with what it `spent` in its own period,
  in one query: whether a run may start. Calls in flight are not read.
  """
  @spec standing(map()) :: [Budget.t()]
  def standing(%{site_id: site_id} = subject), do: subject |> counted() |> with_spent(site_id)

  @doc "The budgets `ids` of `site_id`, each with what it `spent` in its own period, in one query."
  @spec standing(String.t(), [String.t()]) :: [Budget.t()]
  def standing(site_id, ids) when is_list(ids),
    do: Budget |> Ash.Query.filter(id in ^ids) |> with_spent(site_id)

  @doc "The budgets of the teams of bots `ids` of `site_id`, the month's first, each with what it `spent`, in one query."
  @spec of_teams(String.t(), [String.t()]) :: [Budget.t()]
  def of_teams(site_id, ids) do
    Budget
    |> Ash.Query.filter(scope == :team and scope_id in ^ids)
    |> Ash.Query.sort(period: :desc)
    |> with_spent(site_id)
  end

  defp with_spent(query, site_id) do
    today = today(site_id)

    query
    |> Ash.Query.load(spent: %{today: today, first: Date.beginning_of_month(today)})
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
  end

  defp counted(subject) do
    filter =
      for {kind, field} <- @scoped,
          id = Map.get(subject, field),
          not is_nil(id),
          reduce: Ash.Expr.expr(scope == :site) do
        any -> Ash.Expr.expr(^any or (scope == ^kind and scope_id == ^id))
      end

    Ash.Query.filter(Budget, ^filter)
  end

  defp locked(query, false), do: query

  defp locked(query, true),
    do: query |> Ash.Query.sort(id: :asc) |> Ash.Query.lock("FOR NO KEY UPDATE")

  ## Refusals

  @doc false
  def set_refused(_subject, _context),
    do:
      gettext(
        "Only the owner of the level above sets this budget: a publisher of its project for a workflow, the site's owner for a project, a team, a person or the site."
      )

  @doc "Why a budget is not deleted. Ash answers no sentence of the policy for a row it filters out."
  @spec remove_refused() :: String.t()
  def remove_refused,
    do:
      gettext(
        "A budget is deleted only by the owner of the level above it: a publisher of its project for a workflow, the site's owner for a project, a team, a person or the site."
      )

  @doc false
  def raise_refused(_subject, _context),
    do:
      gettext(
        "A budget is raised only by the owner of the level above it: a publisher of its project for a workflow, the site's owner for a project, a team, a person or the site. Its own owner may lower it."
      )
end
