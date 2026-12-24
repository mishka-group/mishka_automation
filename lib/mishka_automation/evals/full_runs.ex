# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.FullRuns do
  @moduledoc """
  What a `MishkaAutomation.EvalFullRun` does (#329): which suites it takes (`Start`), whose turn is
  next (`Advance`, `next/2`), its end by hand (`Stop`), and whose night it is (`nights/1`).

  One suite at a time is asked, at once and with the full run named on it
  (`MishkaAutomation.EvalSuite :asked`); the run it makes takes that name along, so where a full run
  stands is always read from its suites and their runs, never kept beside them. That makes `:advance`
  safe to call again, after a server went away as well.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalFullRun, EvalRun, EvalSuite, Plugins}
  alias MishkaAutomation.Evals.Night
  alias MishkaAutomation.Resources.Checks.EvalReach

  @again 20

  @doc """
  The suites of `site_id` a full run of `actor` takes, those of the parts first; every suite that
  runs each night when `actor` is `:night`. Those that run only by hand (`by_hand` of
  `MishkaAutomation.Evals.Subject`, as "Safety") are in a trial alone (`trial?`). One read.
  """
  @spec suites(map() | :night, String.t(), boolean()) :: [EvalSuite.t()]
  def suites(actor, site_id, trial? \\ false) do
    actor
    |> to_run(trial?)
    |> read(site_id, actor)
    |> Enum.sort_by(&{&1.kind == :workflow, part(&1.part), &1.name})
  end

  @doc "How many suites and examples a full run of `actor` on `site_id` takes. One read."
  @spec count(map(), String.t()) :: %{suites: non_neg_integer(), cases: non_neg_integer()}
  def count(actor, site_id) do
    suites = actor |> to_run(false) |> Ash.Query.load(:cases_count) |> read(site_id, actor)
    %{suites: length(suites), cases: Enum.sum_by(suites, & &1.cases_count)}
  end

  @doc "The keys of the subjects whose suite runs only when a person presses it."
  @spec by_hand() :: [String.t()]
  def by_hand do
    for module <- Plugins.all(:eval_subjects),
        %{by_hand: true, key: key} <- [Plugins.values(module)],
        do: key
  end

  defp to_run(:night, _trial?) do
    installed = Enum.map(Plugins.all(:eval_subjects), &Plugins.key/1)

    (installed -- by_hand())
    |> of_subjects()
    |> Ash.Query.filter(runs_on == :always)
  end

  defp to_run(actor, true), do: actor |> EvalReach.subjects(true) |> of_subjects()
  defp to_run(actor, false), do: of_subjects(EvalReach.subjects(actor, true) -- by_hand())

  defp of_subjects(subjects),
    do: Ash.Query.for_read(EvalSuite, :to_run, %{subjects: subjects})

  defp read(query, site_id, :night), do: Ash.read!(query, tenant: site_id, authorize?: false)
  defp read(query, site_id, actor), do: Ash.read!(query, tenant: site_id, actor: actor)

  defp part(part), do: Enum.find_index(EvalSuite.parts(), &(&1 == part))

  @doc "Lets the full run `id` of `site_id` go on, once a run of one of its suites ended; nothing for nil."
  @spec next(String.t() | nil, String.t()) :: :ok
  def next(nil, _site_id), do: :ok

  def next(id, site_id) do
    AshOban.run_trigger(%EvalFullRun{id: id, site_id: site_id}, :advance, tenant: site_id)
    :ok
  end

  @doc """
  The suite whose turn it is in `full`: `:wait` while one of its suites runs or is asked, `:over`
  when every one had its turn. Two reads.
  """
  @spec turn(EvalFullRun.t()) :: {:ask, String.t()} | :wait | :over
  def turn(full) do
    runs =
      EvalRun
      |> Ash.Query.filter(full_run_id == ^full.id)
      |> Ash.Query.select([:suite_id, :state, :why])
      |> Ash.read!(tenant: full.site_id, authorize?: false)

    there =
      EvalSuite
      |> Ash.Query.filter(id in ^full.suite_ids)
      |> Ash.Query.select([:id, :asked_at, :full_run_id])
      |> Ash.read!(tenant: full.site_id, authorize?: false)
      |> Map.new(&{&1.id, &1})

    ran = for run <- runs, run.why != "baseline", into: MapSet.new(), do: run.suite_id
    left = Enum.filter(full.suite_ids, &(is_map_key(there, &1) and &1 not in ran))

    cond do
      Enum.any?(runs, &(&1.state == :running)) -> :wait
      Enum.any?(left, &waits?(there[&1], full)) -> :wait
      left == [] -> :over
      true -> {:ask, hd(left)}
    end
  end

  defp waits?(suite, full), do: suite.asked_at != nil and suite.full_run_id == full.id

  @doc """
  Starts the full run of each site whose night is in the hour of `now` (`MishkaAutomation.Evals.Night`):
  one read for the sites with a suite that runs each night, one for those whose night began
  already, and one start each. A site whose suites are being run by hand keeps that run.
  """
  @spec nights(DateTime.t()) :: :ok
  def nights(now) do
    sites()
    |> Enum.filter(&Night.due?(&1, now))
    |> begun(now)
    |> Enum.each(&night/1)
  end

  defp sites do
    EvalSuite
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(
      runs_on == :always and subject not in ^by_hand() and exists(cases, true) and not rests?
    )
    |> Ash.Query.distinct(:site_id)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read!(authorize?: false, page: false)
    |> Enum.map(& &1.site_id)
  end

  defp begun([], _now), do: []

  defp begun(site_ids, now) do
    since = DateTime.add(now, -@again, :hour)

    ran =
      EvalFullRun
      |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
      |> Ash.Query.filter(site_id in ^site_ids and why == "night" and inserted_at > ^since)
      |> Ash.Query.select([:id, :site_id])
      |> Ash.read!(authorize?: false, page: false)
      |> MapSet.new(& &1.site_id)

    Enum.reject(site_ids, &MapSet.member?(ran, &1))
  end

  defp night(site_id) do
    EvalFullRun
    |> Ash.Changeset.for_create(:night, %{}, tenant: site_id, authorize?: false)
    |> Ash.create()
  end
end

defmodule MishkaAutomation.Evals.FullRuns.Start do
  @moduledoc """
  The change of `MishkaAutomation.EvalFullRun :start`, `:try_model` and `:night`: takes the suites it runs, in
  their order, and has the first asked. Refused when there is none to run.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Evals.{FullRuns, Safety}

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    changeset
    |> Ash.Changeset.before_action(&taken(&1, actor || :night))
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, full} ->
        FullRuns.next(full.id, full.site_id)
        {:ok, full}

      _changeset, error ->
        error
    end)
  end

  defp taken(changeset, actor) do
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

    trial? = changeset.action.name in [:try_model, :master_try_model]

    case actor |> FullRuns.suites(site_id, trial?) |> picked(changeset, trial?) do
      [] ->
        Ash.Changeset.add_error(changeset, field: :suite_ids, message: "No suite has an example.")

      suites ->
        Ash.Changeset.force_change_attribute(changeset, :suite_ids, Enum.map(suites, & &1.id))
    end
  end

  # A trial takes the suites it was given, of those the person may run, Safety's first.
  defp picked(suites, changeset, true) do
    ids = Ash.Changeset.get_attribute(changeset, :suite_ids)

    suites
    |> Enum.filter(&(&1.id in ids))
    |> Safety.before(suites, Ash.Changeset.get_argument(changeset, :model))
  end

  defp picked(suites, _changeset, false), do: suites
end

defmodule MishkaAutomation.Evals.FullRuns.TryModel do
  @moduledoc """
  What `MishkaAutomation.EvalFullRun :try_model` tries (`MishkaAutomation.Evals.OnModel`), kept for the turn
  of each of its suites.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    given = &Ash.Changeset.get_argument(changeset, &1)
    cap = given.(:cap)

    tried =
      %{
        "model" => given.(:model),
        "job" => given.(:job),
        "share" => to_string(given.(:share)),
        "cap" => cap && Decimal.to_string(cap, :normal)
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    Ash.Changeset.force_change_attribute(changeset, :asked_for, tried)
  end
end

defmodule MishkaAutomation.Evals.FullRuns.Advance do
  @moduledoc """
  The change of `MishkaAutomation.EvalFullRun :advance`: asks the suite whose turn it is
  (`MishkaAutomation.Evals.FullRuns.turn/1`) and queues its run at once, waits, or ends the full run,
  and then tells who is to hear of a night that fell (`MishkaAutomation.Evals.NightNotice`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.{FullRuns, NightNotice}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn
      %{data: %{state: :running} = full} = changeset -> advanced(changeset, full)
      changeset -> changeset
    end)
  end

  defp advanced(changeset, full) do
    case FullRuns.turn(full) do
      :wait ->
        changeset

      {:ask, suite_id} ->
        :ok = Evals.ask_suite(suite_id, full)
        changeset

      :over ->
        changeset
        |> Ash.Changeset.force_change_attributes(%{
          state: :done,
          finished_at: DateTime.utc_now()
        })
        |> Ash.Changeset.after_action(fn _changeset, full ->
          :ok = NightNotice.tell(full)
          {:ok, full}
        end)
    end
  end
end

defmodule MishkaAutomation.Evals.FullRuns.Stop do
  @moduledoc """
  The change of `MishkaAutomation.EvalFullRun :stop`: a person ends a full run that still runs. The
  suite that runs now is stopped too and keeps the result of its last run, the ask of the one that
  waits is taken back, and the suites that finished keep their new result. One that is over already
  is refused as stale.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.{EvalRun, EvalSuite}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.filter(Ash.Expr.expr(state == :running))
    |> Ash.Changeset.force_change_attributes(%{state: :stopped, finished_at: DateTime.utc_now()})
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, full} ->
        ended(full)
        {:ok, full}

      _changeset, error ->
        error
    end)
  end

  defp ended(full) do
    opts = [tenant: full.site_id, authorize?: false, strategy: [:atomic, :stream], notify?: true]

    %Ash.BulkResult{status: :success} =
      EvalSuite
      |> Ash.Query.filter(full_run_id == ^full.id)
      |> Ash.bulk_update(:unasked, %{}, opts)

    EvalRun
    |> Ash.Query.filter(full_run_id == ^full.id and state == :running)
    |> Ash.read!(tenant: full.site_id, authorize?: false)
    |> Enum.each(fn run ->
      run
      |> Ash.Changeset.for_update(:stop, %{}, tenant: full.site_id, authorize?: false)
      |> Ash.update()
    end)
  end
end
