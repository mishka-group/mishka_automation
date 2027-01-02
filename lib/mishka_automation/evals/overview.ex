# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Overview do
  @moduledoc """
  What the Evals page reads besides its table (#329), as the person on the page, so a part they may
  not read gives none of its numbers. A master on All sites reads every site's.

    * `numbers/1`, the tiles, the counts of the table's views, "Latest run" and "Got worse since the
      last change": five reads, whatever the site holds.
    * `full/1`, the newest full run of the site, and `fulls/2`, the newest one of each site, a page at a
      time, for a master on All sites: one read, whatever the number of sites.
    * `full_run/2`, the suites of one full run, when its drawer opens.

  The suite of an archived workflow rests, so none of its examples or runs is in a number, and neither is a
  run of a suite with no example left.

  A share is counted from the newest finished run of each suite, over the examples that gave a
  result, and leaves out a suite that cannot be checked now or whose newest run could not run
  (`MishkaAutomation.EvalSuite`, `unready` and `could_not`): what no model answers today is not
  "passing on the models in use".
  """

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalFullRun, EvalResult, EvalRun, Evals, EvalSuite, Scope}
  alias MishkaAutomation.Evals.{FullRuns, Month, OnModel, Why}
  alias MishkaAutomation.Resources.Preparations.EvalSuiteList
  alias MishkaAutomation.Settings.SiteLimits

  @worse 20
  @template MishkaAutomation.Evals.FromTemplate.source()
  @suite [:id, :site_id, :subject, :part, :kind, :name, :stops, :bar, :workflow_id]
  @run [:id, :site_id, :suite_id, :state, :why, :cases, :done, :passing, :no_result, :worse, :bar] ++
         [:passed, :finished_at, :ms, :failure]

  @typedoc "What `numbers/1` answers."
  @type numbers :: %{
          views: %{atom() => non_neg_integer()},
          cases: %{atom() => non_neg_integer()},
          runs: [EvalRun.t()],
          latest: EvalRun.t() | nil,
          passing: non_neg_integer(),
          counted: non_neg_integer(),
          worse: non_neg_integer(),
          worse_suites: non_neg_integer(),
          broke: [map()],
          month_used: Decimal.t() | nil
        }

  @doc "The numbers of the page for `user`."
  @spec numbers(map()) :: numbers()
  def numbers(user) do
    opts = reader(user)
    runs = newest(EvalRun, opts)
    checked = checked(runs)
    worse = Enum.filter(checked, &(&1.worse > 0))

    %{
      views: opts |> views() |> Map.put(:failing, Enum.count(runs, & &1.under_bar)),
      cases: cases(opts),
      runs: runs,
      latest: latest(opts),
      passing: passing(checked),
      counted: counted(checked),
      worse: Enum.sum_by(worse, & &1.worse),
      worse_suites: length(worse),
      broke: broke(worse, opts),
      month_used: month_used(user.site_id)
    }
  end

  # The site's limit for a month, once its runs have used it.
  defp month_used(site_id), do: if(Month.used_up?(site_id), do: SiteLimits.eval_month(site_id))

  @doc """
  How many cases pass of those checked, over the newest run of each suite `user` may read: every
  suite for `:parts`, the workflows' alone for `:workflows`, those of one part for `{:part, part}`
  (`MishkaAutomationWeb.Evals.Pill`),
  with how many `suites` were checked, how many of them are `under` their bar and how many cases
  got `worse`. One read.
  """
  @spec sums(map(), :parts | :workflows | {:part, atom()}) :: %{
          passing: non_neg_integer(),
          counted: non_neg_integer(),
          suites: non_neg_integer(),
          under: non_neg_integer(),
          worse: non_neg_integer()
        }
  def sums(user, view) do
    checked = view |> of_view() |> newest(reader(user)) |> checked()

    %{
      passing: passing(checked),
      counted: counted(checked),
      suites: length(checked),
      under: Enum.count(checked, & &1.under_bar),
      worse: Enum.sum_by(checked, & &1.worse)
    }
  end

  defp of_view(:workflows), do: Ash.Query.filter(EvalRun, suite.kind == :workflow)
  defp of_view({:part, part}), do: Ash.Query.filter(EvalRun, suite.part == ^part)
  defp of_view(_every), do: Ash.Query.new(EvalRun)

  defp checked(runs),
    do: Enum.filter(runs, &(is_nil(&1.suite.unready) and is_nil(&1.suite.could_not)))

  defp passing(runs), do: Enum.sum_by(runs, & &1.passing)
  defp counted(runs), do: Enum.sum_by(runs, &(&1.cases - &1.no_result))

  @doc "The options a read of the page takes for `user`: their site, or every one of a master's."
  @spec reader(map()) :: keyword()
  def reader(%{site_id: site_id} = user), do: [actor: user, tenant: site_id]

  defp views(opts) do
    counts =
      for view <- [:parts, :plugins, :workflows],
          do: {view, :count, query: EvalSuiteList.kept(Ash.Query.new(EvalSuite), view)}

    EvalSuite
    |> Ash.Query.for_read(:overview, %{}, opts)
    |> Ash.Query.unset([:load, :sort])
    |> Ash.aggregate!(counts, opts)
  end

  defp cases(opts) do
    counts =
      for {key, query} <- [
            all: Ash.Query.new(EvalCase),
            hand:
              Ash.Query.filter(
                EvalCase,
                origin == :hand and (is_nil(source) or source not in ["samples", ^@template])
              ),
            sample: Ash.Query.filter(EvalCase, origin == :hand and source == "samples"),
            plugin:
              Ash.Query.filter(
                EvalCase,
                origin == :plugin or (origin == :hand and source == ^@template)
              ),
            run: Ash.Query.filter(EvalCase, origin == :run),
            held: Ash.Query.filter(EvalCase, held),
            night:
              Ash.Query.filter(
                EvalCase,
                suite.runs_on == :always and suite.subject not in ^FullRuns.by_hand()
              )
          ],
          do: {key, :count, query: query}

    EvalCase
    |> Ash.Query.for_read(:everywhere, %{}, opts)
    |> Ash.Query.filter(is_nil(wrong_at) and not suite.rests?)
    |> Ash.aggregate!(counts, opts)
  end

  # The newest finished run of each suite, the newest first, with its suite.
  defp newest(query, opts) do
    query
    |> Ash.Query.for_read(:everywhere, %{}, opts)
    |> Ash.Query.filter(state == :done and not suite.rests?)
    |> Ash.Query.distinct(:suite_id)
    |> Ash.Query.distinct_sort(finished_at: :desc)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.select(@run)
    |> Ash.Query.load([:under_bar, suite: suite(opts)])
    |> Ash.read!(opts)
    |> Enum.filter(&(&1.suite != nil and &1.suite.cases_count > 0))
  end

  # The newest run that ended, however it did.
  defp latest(opts) do
    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, opts)
    |> Ash.Query.filter(state != :running and not is_nil(finished_at) and why not in ^Why.aside())
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select(@run)
    |> Ash.Query.load(suite: suite(opts))
    |> Ash.read_one!(opts)
    |> with_suite()
  end

  defp with_suite(%{suite: %{}} = run), do: run
  defp with_suite(_none), do: nil

  # On All sites each one comes with its site.
  defp suite(opts) do
    EvalSuite
    |> Ash.Query.select(@suite)
    |> Ash.Query.load([:shown_name, :unready, :could_not, :cases_count])
    |> Ash.Query.load(if(opts[:tenant], do: [], else: [:site]))
  end

  # The examples that passed in the run before and do not in the newest one.
  defp broke([], _opts), do: []

  defp broke(runs, opts) do
    by_id = Map.new(runs, &{&1.id, &1})

    results =
      EvalResult
      |> Ash.Query.for_read(:everywhere, %{}, opts)
      |> Ash.Query.filter(run_id in ^Map.keys(by_id) and change == :broke)
      |> Ash.Query.sort(inserted_at: :desc, name: :asc)
      |> Ash.Query.select([:id, :run_id, :case_id, :name, :state, :change, :passed, :verdicts])
      |> Ash.Query.limit(@worse)
      |> Ash.Query.load(case: Ash.Query.select(EvalCase, [:id, :site_id, :expect, :origin]))
      |> Ash.read!(opts)

    names =
      results
      |> Enum.map(& &1.case)
      |> Enum.reject(&is_nil/1)
      |> Evals.named(opts[:actor])

    Enum.map(
      results,
      &%{
        result: &1,
        run: by_id[&1.run_id],
        suite: by_id[&1.run_id].suite,
        kase: &1.case,
        names: names[&1.case_id] || []
      }
    )
  end

  @doc "The newest full run of the person's site, running or over; nil on All sites (`fulls/2`) and without Evals."
  @spec full(map()) :: EvalFullRun.t() | nil
  def full(%{site_id: nil}), do: nil

  def full(user) do
    opts = reader(user)

    case Ash.can?({EvalFullRun, :newest}, user, tenant: user.site_id) do
      true -> EvalFullRun |> Ash.Query.for_read(:newest, %{}, opts) |> Ash.read_one!(opts)
      false -> nil
    end
  end

  @doc """
  The newest full run of each site, the newest first, with its site: the first `limit` of them, and whether
  there are `more?`. For a master on All sites; none for anyone else, whose own is `full/1`. One read.
  """
  @spec fulls(map(), pos_integer()) :: %{rows: [EvalFullRun.t()], more?: boolean()}
  def fulls(user, limit \\ 10)

  def fulls(%{site_id: nil} = user, limit) do
    query = Ash.Query.for_read(EvalFullRun, :master_newest, %{}, actor: user)

    case Ash.read(query, page: [limit: limit]) do
      {:ok, %{results: rows, more?: more?}} -> %{rows: rows, more?: more?}
      {:error, _refused} -> %{rows: [], more?: false}
    end
  end

  def fulls(_site_admin, _limit), do: %{rows: [], more?: false}

  @doc """
  The newest trial of a model on the suites of the person's site (`MishkaAutomation.EvalFullRun
  :try_model`), or of any site, with its `site`, for a master on All sites: its `model` by name, and once it
  is over `tried`, each of its runs the person may read with its suite and where it stands at the bar
  (`MishkaAutomation.Evals.OnModel.stands/2`). Nil without Evals.
  """
  @spec trial(map()) :: map() | nil
  def trial(user) do
    action = Scope.action(user, :newest_trial)
    opts = reader(user)

    with true <- Ash.can?({EvalFullRun, action}, user, tenant: user.site_id),
         %{} = trial <-
           EvalFullRun
           |> Ash.Query.for_read(action, %{}, opts)
           |> Ash.Query.limit(1)
           |> Ash.read_one!(opts) do
      trial |> Map.from_struct() |> Map.merge(%{model: model(trial), tried: tried(trial, user)})
    else
      _none -> nil
    end
  end

  defp model(%{site_id: site_id, asked_for: %{"model" => id}}),
    do: Enum.find_value(OnModel.models(site_id), fn {name, key} -> key == id && name end)

  defp tried(%{state: :running}, _user), do: []

  defp tried(trial, user) do
    for run <- full_run(user, trial.id),
        run.why == "model",
        do: Map.put(run, :standing, OnModel.stands(run, run.suite))
  end

  @doc "The runs of the full run `id` the person may read, in the order they ended, with their suites."
  @spec full_run(map(), String.t()) :: [EvalRun.t()]
  def full_run(user, id) do
    opts = reader(user)

    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, opts)
    |> Ash.Query.filter(full_run_id == ^id)
    |> Ash.Query.sort(finished_at: :asc)
    |> Ash.Query.select([:model | @run])
    |> Ash.Query.load(suite: suite(opts))
    |> Ash.read!(opts)
    |> Enum.filter(& &1.suite)
  end
end
