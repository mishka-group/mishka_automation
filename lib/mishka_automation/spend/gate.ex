# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Gate do
  @moduledoc """
  The budget gate's decision (#258), pure: the budgets a call counts against with what each spent
  in its period, and the call's worst case, in; go, the cheaper model or stop, out. No query.

  Each budget is looked at with the call added (`spent` + `worst`):

    * **held** when its period already spent its cap, or this call would pass it;
    * **near** from its warning line (`warn_at`, 80% unless set) up to the cap;
    * **on track** below the line.

  The **tightest** one decides: a held one before a near one before one on track, and among
  equals the one at the higher share of its cap (a day's before a month's, then the narrower
  scope, on a tie). A held one stops the call; when the call alone could cost more than the whole
  cap of one, that one decides (`:too_big`): no period and no other call's end gives it room. A near one moves the call to the job's cheaper
  model when the budget says so (`at_limit: :cheaper`), the job allows it (`cheaper?:`, off for
  the judge) and every workflow budget among them says so too; otherwise the call goes on its own
  model and stops only at the cap.

  Before that, `run_limit/3` holds one run to the least its budgets give it: what it may spend
  (`per_run`) and how many times a loop of it may go around (`per_loop`).

      iex> budget = %{id: "b", scope: :site, period: :month, cap: Decimal.new(100), warn_at: 80,
      ...>            at_limit: :cheaper}
      iex> {decision, _line} =
      ...>   MishkaAutomation.Spend.Gate.decide([%{budget: budget, spent: Decimal.new(85)}],
      ...>     Decimal.new(0), cheaper?: true)
      iex> decision
      :cheaper
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Spend.{Page, State}

  @million Decimal.new(1_000_000)
  @states %{held: 3, near: 2, on_track: 1}
  @periods %{day: 2, month: 1}
  @scopes %{person: 5, workflow: 4, team: 3, project: 2, site: 1}

  @typedoc "One budget a call counts against and what its period spent."
  @type line :: %{budget: map(), spent: Decimal.t()}

  @typedoc "The tightest budget as the gate saw it: with the call added, its state and share."
  @type tightest :: %{
          budget: map(),
          spent: Decimal.t(),
          after: Decimal.t(),
          state: :on_track | :near | :held,
          share: non_neg_integer()
        }

  @typedoc "What the call does."
  @type decision :: :go | :near | :cheaper | :stop | :too_big

  @doc """
  The decision for a call whose worst case is `worst` dollars, over `lines` (see the moduledoc),
  with the tightest budget; `{:go, nil}` when no budget applies. `opts`: `cheaper?:` whether the
  call's job may move to its cheaper model (false unless given).
  """
  @spec decide([line()], Decimal.t(), keyword()) :: {decision(), tightest() | nil}
  def decide([], _worst, _opts), do: {:go, nil}

  def decide(lines, %Decimal{} = worst, opts) do
    seen = Enum.map(lines, &seen(&1, worst))

    case Enum.filter(seen, &Decimal.gt?(worst, &1.budget.cap)) do
      [] ->
        tightest = Enum.max_by(seen, &rank/1)
        {decision(tightest, cheaper?(lines, Keyword.get(opts, :cheaper?, false))), tightest}

      too_small ->
        {:too_big, Enum.max_by(too_small, &rank/1)}
    end
  end

  defp seen(%{budget: budget, spent: spent}, worst) do
    after_call = Decimal.add(spent, worst)

    %{
      budget: budget,
      spent: spent,
      after: after_call,
      state: state(budget, spent, after_call),
      share: State.share(after_call, budget.cap)
    }
  end

  defp state(%{cap: cap, warn_at: warn_at}, spent, after_call) do
    cond do
      Decimal.compare(spent, cap) != :lt -> :held
      Decimal.compare(after_call, cap) == :gt -> :held
      Decimal.compare(Decimal.mult(after_call, 100), Decimal.mult(cap, warn_at)) != :lt -> :near
      true -> :on_track
    end
  end

  defp rank(%{state: state, share: share, budget: budget}),
    do: {@states[state], share, @periods[budget.period], @scopes[budget.scope]}

  defp cheaper?(lines, job_allows?),
    do:
      job_allows? and
        not Enum.any?(
          lines,
          &match?(%{budget: %{scope: :workflow, at_limit: other}} when other != :cheaper, &1)
        )

  defp decision(%{state: :held}, _cheaper?), do: :stop
  defp decision(%{state: :near, budget: %{at_limit: :cheaper}}, true), do: :cheaper
  defp decision(%{state: :near}, _cheaper?), do: :near
  defp decision(%{state: :on_track}, _cheaper?), do: :go

  @doc """
  The limit of its run a call passes, over the call's `budgets`: `{:per_loop, budget}` when the
  step is reached for the `visit`th time and a budget lets a loop go around fewer times;
  `{:per_run, budget}` when what the run spent with this call's worst case is over what a budget
  lets one run spend; the budget with the least decides. nil when it passes none. `run` is
  `%{visit:, after:}`, `after` nil for a call of no run.

      iex> budget = %{per_run: Decimal.new("0.50"), per_loop: 3}
      iex> MishkaAutomation.Spend.Gate.run_limit([budget], %{visit: 4, after: nil})
      {:per_loop, %{per_run: Decimal.new("0.50"), per_loop: 3}}
      iex> MishkaAutomation.Spend.Gate.run_limit([budget], %{visit: 1, after: Decimal.new("0.50")})
      nil
  """
  @spec run_limit([map()], %{visit: pos_integer(), after: Decimal.t() | nil}) ::
          {:per_run | :per_loop, map()} | nil
  def run_limit(budgets, %{visit: visit, after: after_call}) do
    cond do
      budget = passed(budgets, :per_loop, visit) -> {:per_loop, budget}
      budget = passed(budgets, :per_run, after_call) -> {:per_run, budget}
      true -> nil
    end
  end

  defp passed(_budgets, _field, nil), do: nil

  defp passed(budgets, field, used) do
    budgets
    |> Enum.filter(&(Map.fetch!(&1, field) != nil and Decimal.gt?(used, Map.fetch!(&1, field))))
    |> Enum.min_by(&Decimal.to_float(Decimal.new(Map.fetch!(&1, field))), fn -> nil end)
  end

  @doc """
  The most a call may cost, in dollars: `tokens_in` at `prices.input`, or at `prices.cache_write`
  when that is higher (a prompt written to the cache costs that), and `tokens_out` (its output
  cap) at `prices.output`, each in dollars a million tokens; a price that is nil counts as zero.

      iex> MishkaAutomation.Spend.Gate.worst(1_000, 500, %{input: Decimal.new(3), output: nil})
      Decimal.new("0.003")

      iex> MishkaAutomation.Spend.Gate.worst(1_000, 0,
      ...>   %{input: Decimal.new(3), output: nil, cache_write: Decimal.new("3.75")})
      Decimal.new("0.00375")
  """
  @spec worst(non_neg_integer(), non_neg_integer(), %{
          required(:input) => term(),
          required(:output) => term(),
          optional(:cache_write) => term()
        }) :: Decimal.t()
  def worst(tokens_in, tokens_out, prices) do
    tokens_in
    |> priced(input(prices))
    |> Decimal.add(priced(tokens_out, prices.output))
    |> Decimal.div(@million)
  end

  defp input(prices),
    do:
      [prices.input, prices[:cache_write]]
      |> Enum.filter(&match?(%Decimal{}, &1))
      |> Enum.max(Decimal, fn -> nil end)

  defp priced(_tokens, nil), do: Decimal.new(0)
  defp priced(tokens, %Decimal{} = price), do: Decimal.mult(Decimal.new(tokens), price)

  @doc """
  What a stopped call, and a run not started, say of `budget`: "Held: the site's budget of the month
  is spent.", or that it is 0.
  """
  @spec said(map()) :: String.t()
  def said(%{cap: %Decimal{coef: 0}} = budget),
    do:
      plain("default", gettext_noop("Held: {$budget} is 0, so nothing that costs may run."),
        budget: named(budget)
      )

  def said(budget),
    do: plain("default", gettext_noop("Held: {$budget} is spent."), budget: named(budget))

  @doc """
  What a call says that alone could cost more than the whole `cap` of what `named` names, in US
  dollars, and what a person can do: "Stopped: this call could cost $12.00, more than the site's
  budget of the day holds in all ($10.00). Raise that amount, make the longest answer shorter, or
  use a cheaper model."
  """
  @spec too_big(String.t(), Decimal.t(), Decimal.t()) :: String.t()
  def too_big(named, worst, cap),
    do:
      plain(
        "default",
        gettext_noop(
          "Stopped: this call could cost {$worst}, more than {$budget} holds in all ({$cap}). Raise that amount, make the longest answer shorter, or use a cheaper model."
        ),
        worst: Page.money(worst),
        budget: named,
        cap: Page.money(cap)
      )

  @typedoc """
  What stopped a call before it was sent, as the row of its step keeps it (`call_stopped_by` of
  `MishkaAutomation.StepRun`): the `"id"` of a budget or of the model provider whose cap it is, with the
  `"field"` of a budget's own limit of a run (`"per_run"` or `"per_loop"`), or the `"group"` whose budget
  it is; empty for a plugin that gave no more than its sentence.
  """
  @type call_stopped_by :: %{optional(String.t()) => String.t()}

  @doc """
  Whether the call of the step `step_run` was stopped before it was sent. A row written before it
  kept `call_stopped_by` is read by its sentence, which only an English site wrote so.

      iex> MishkaAutomation.Spend.Gate.stopped?(%{call_stopped_by: %{}, error: "Angehalten."})
      true
      iex> MishkaAutomation.Spend.Gate.stopped?(%{call_stopped_by: nil, error: "The page is gone."})
      false
  """
  @spec stopped?(%{
          required(:call_stopped_by) => call_stopped_by() | nil,
          required(:error) => String.t() | nil,
          optional(atom()) => term()
        }) :: boolean()
  def stopped?(%{call_stopped_by: %{}}), do: true
  def stopped?(%{error: error}), do: refusal?(error)

  @doc """
  Whether what stopped the step's call is a budget or a provider's cap, which stops every call like it:
  not a limit of its own run (`"field"`, `"group"`), and not a plugin that says no more than its sentence.

      iex> MishkaAutomation.Spend.Gate.holds_all?(%{call_stopped_by: %{"id" => "b1"}})
      true
      iex> MishkaAutomation.Spend.Gate.holds_all?(%{call_stopped_by: %{"id" => "b1", "field" => "per_run"}})
      false
  """
  @spec holds_all?(%{
          required(:call_stopped_by) => call_stopped_by() | nil,
          optional(atom()) => term()
        }) :: boolean()
  def holds_all?(%{call_stopped_by: %{"id" => _budget} = by}), do: by["field"] == nil
  def holds_all?(_step_run), do: false

  @doc """
  Whether `sentence`, the error of a step or a run, is a refusal of a budget, a cap or a plugin
  before the model was called ("Held: …", "Stopped: …"). It knows only an English one: a
  step's row is asked with `stopped?/1`.
  """
  @spec refusal?(term()) :: boolean()
  def refusal?("Held: " <> _what), do: true
  def refusal?("Stopped: " <> _what), do: true
  def refusal?(_sentence), do: false

  @doc """
  The field of a budget a refusal says to raise, when it is one of a run's own limits: `:per_run`
  ("At most, for one run"), `:per_loop` ("A loop may go around at most"), else nil.

      iex> MishkaAutomation.Spend.Gate.names_field(~s(Raise "At most, for one run" in that budget))
      :per_run
      iex> MishkaAutomation.Spend.Gate.names_field("Held: the site's budget of the day is spent.")
      nil
  """
  @spec names_field(String.t()) :: :per_run | :per_loop | nil
  def names_field(refusal) do
    cond do
      String.contains?(refusal, ~s("At most, for one run")) -> :per_run
      String.contains?(refusal, ~s("A loop may go around at most")) -> :per_loop
      true -> nil
    end
  end

  @doc ~s(A budget as a sentence names it: "this workflow's budget of the month".)
  @spec named(map()) :: String.t()
  def named(%{scope: scope, period: period}), do: plain("default", phrase(scope, period), [])

  defp phrase(:site, :month), do: gettext_noop("the site's budget of the month")
  defp phrase(:site, :day), do: gettext_noop("the site's budget of the day")
  defp phrase(:project, :month), do: gettext_noop("this project's budget of the month")
  defp phrase(:project, :day), do: gettext_noop("this project's budget of the day")
  defp phrase(:workflow, :month), do: gettext_noop("this workflow's budget of the month")
  defp phrase(:workflow, :day), do: gettext_noop("this workflow's budget of the day")
  defp phrase(:team, :month), do: gettext_noop("this team's budget of the month")
  defp phrase(:team, :day), do: gettext_noop("this team's budget of the day")
  defp phrase(:person, :month), do: gettext_noop("this person's budget of the month")
  defp phrase(:person, :day), do: gettext_noop("this person's budget of the day")

  @doc """
  The tokens a prompt of `bytes` bytes is taken to hold for its worst case: one for every four
  bytes, rounded up, which counts high for words outside the Latin script.
  """
  @spec tokens(non_neg_integer()) :: non_neg_integer()
  def tokens(bytes), do: div(bytes + 3, 4)
end
