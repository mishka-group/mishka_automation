# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Limits do
  @moduledoc """
  The three times that keep every Automation job inside Oban's Lifeline (ADR 0006), from
  `MishkaAutomation.Settings.Defaults` (`engine:` in the app config):

  | Name | Default | Meaning |
  |---|---|---|
  | `slice_seconds` | 600 | after this long a job stops at the next step and queues its successor |
  | `attempt_max_seconds` | 1200 | the longest one unbroken attempt of a step may run |
  | `job_timeout_seconds` | 1500 | Oban ends any Automation job here; every trigger uses it |

  Lifeline rescues a job by its start time alone (`deps/oban/lib/oban/lifeline.ex`,
  `Oban.Engines.Basic.rescue_jobs/3`), so a job still running after `rescue_after` (30 minutes in
  the CMS) would run twice. `check/1` holds the invariant `attempt_max + 60 <= job_timeout` and
  `job_timeout + 60 <= rescue_after`; a job refuses to start when it does not hold.

  A step's own time limit (`timeout_seconds`, else the workflow's `limits.step_seconds`; `0` is no
  limit) is held to `attempt_max_seconds` for one attempt: longer work waits and looks again, or
  is split into checkpointed calls.

  ## Steps at once

  A site runs at most its "steps at once" (`MishkaAutomation.Settings.Defaults.steps_at_once/1`,
  4 by default) at a time over all its runs and branches, so one site never takes every slot of
  the `automation_runs` queue. Its "model calls at once" (`calls_at_once/1`, 20) does the same for the steps of
  the call lane (`MishkaAutomation.Engine.Lane`), and neither counts a step of the other. A run's or a
  branch's job asks `room/1` as it comes in (`MishkaAutomation.Engine.Door`): one
  count of the site's step runs of its lane still `running`, younger than `attempt_max_seconds` (a row a dead
  job left behind stops counting then). Over it, the job snoozes
  (`AshOban.Errors.SnoozeJob`) for a few seconds without spending an attempt. Two jobs may pass
  the check at the same instant, so the limit is soft. A sandbox run is never held back.

  A job whose own step is among the running ones goes on, however many there are: a deploy cut it, or its
  server was lost, and its step has its place still. Else the steps a deploy cut would hold each other back.

  ## Telemetry

    * `[:mishka_cms, :automation_engine, :unsafe_limits]` when `check/1` refuses, with `:reason`.
    * `[:mishka_cms, :automation_engine, :snoozed]` when a job found its site at its steps (or model calls) at
      once, with the measurements `:running` and `:limit` and the metadata `:site_id`, `:run_id`,
      `:branch_id` (nil for a run's own job) and `:lane`.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.Settings.Defaults

  @snooze_seconds 5

  @rescue_after_seconds 1800

  @own_line 1_000

  @typedoc "A run's or a branch's job, as its site's limits count it."
  @type job :: %{
          required(:site_id) => String.t(),
          required(:run_id) => String.t(),
          required(:branch_id) => String.t() | nil,
          required(:lane) => MishkaAutomation.Engine.Lane.t() | nil,
          optional(:sandbox) => boolean()
        }

  @doc """
  How many step runs the run of `state` may make by now. The workflow's own `max_steps` counts each
  of them. With none, the run's own line may make #{@own_line}, so a loop that never ends is stopped,
  and what its groups made beside it does not count (`in_groups/2`): the items limit and
  `max_branches` hold those.

      iex> MishkaAutomation.Engine.Limits.step_runs(%{limits: %{max_steps: 5}, data: %{}})
      5
      iex> data = MishkaAutomation.Engine.Limits.in_groups(%{}, 4_000)
      iex> MishkaAutomation.Engine.Limits.step_runs(%{limits: %{max_steps: nil}, data: data})
      5000
  """
  @spec step_runs(map()) :: pos_integer()
  def step_runs(%{limits: %{max_steps: max}}) when is_integer(max), do: max
  def step_runs(%{data: data}), do: @own_line + Map.get(data, "group_steps", 0)

  @doc "The run's data, told that a group of it made `steps` step runs."
  @spec in_groups(map(), non_neg_integer()) :: map()
  def in_groups(data, 0), do: data
  def in_groups(data, steps), do: Map.update(data, "group_steps", steps, &(&1 + steps))

  @doc "The engine's times, in seconds."
  @spec get() :: %{slice: pos_integer(), attempt_max: pos_integer(), job_timeout: pos_integer()}
  def get do
    engine = Defaults.get().engine

    %{
      slice: engine.slice_seconds,
      attempt_max: engine.attempt_max_seconds,
      job_timeout: engine.job_timeout_seconds
    }
  end

  @doc "Every Automation trigger's Oban timeout, in milliseconds."
  @spec job_timeout(term()) :: pos_integer()
  def job_timeout(_job), do: :timer.seconds(get().job_timeout)

  @doc """
  Whether the times are safe under Lifeline's `rescue_after` (seconds; the CMS's 30 minutes when
  the host's Oban config does not say).
  """
  @spec check(pos_integer()) :: :ok | {:error, String.t()}
  def check(rescue_after \\ rescue_after()) do
    %{attempt_max: attempt, job_timeout: job} = get()

    reason =
      cond do
        attempt + 60 > job ->
          "attempt_max_seconds must be at least 60 below job_timeout_seconds"

        job + 60 > rescue_after ->
          "job_timeout_seconds must be at least 60 below Lifeline's rescue_after"

        true ->
          nil
      end

    refused(reason)
  end

  defp refused(nil), do: :ok

  defp refused(reason) do
    :telemetry.execute([:mishka_cms, :automation_engine, :unsafe_limits], %{}, %{reason: reason})
    {:error, reason}
  end

  defp rescue_after do
    Application.get_env(:mishka_automation, :lifeline_rescue_after_seconds, @rescue_after_seconds)
  end

  @doc "One attempt's timeout in milliseconds: the step's own (or the workflow's), held to `attempt_max`."
  @spec attempt_ms(map(), map()) :: pos_integer()
  def attempt_ms(step, limits) do
    max = get().attempt_max

    seconds =
      case step["timeout_seconds"] || Map.get(limits, :step_seconds) || 300 do
        0 -> max
        own -> min(own, max)
      end

    :timer.seconds(seconds)
  end

  @doc "A step's own time limit over all its calls, in milliseconds, or nil for no limit."
  @spec step_ms(map(), map()) :: pos_integer() | nil
  def step_ms(step, limits) do
    case step["timeout_seconds"] || Map.get(limits, :step_seconds) || 300 do
      0 -> nil
      seconds -> :timer.seconds(seconds)
    end
  end

  @doc """
  Whether a job that started at `started` (monotonic milliseconds) and has run a step already
  should stop before the next one: past its slice, or with no room left for one more attempt.
  """
  @spec yield?(integer(), boolean(), integer()) :: boolean()
  def yield?(_started, false, _now), do: false

  def yield?(started, true, now) do
    %{slice: slice, attempt_max: attempt, job_timeout: job} = get()
    elapsed = div(now - started, 1000)
    elapsed >= slice or elapsed + attempt > job
  end

  @doc """
  Whether the job of `job` may walk now: `:ok`, or `{:error, snooze}` with an `AshOban.Errors.SnoozeJob`
  when its site already runs as many steps of its lane as it may. `:branch_id` is nil for a run's own job,
  `:lane` nil for work no queue runs, which counts as work. `MishkaAutomation.Engine.Door.enter/2` asks it.
  """
  @spec room(job()) :: :ok | {:error, Exception.t()}
  def room(%{sandbox: true}), do: :ok

  def room(job) do
    limit = at_once(job)

    case running(job) do
      %{own: 0, all: running} when running >= limit -> snoozed(job, running, limit)
      _room -> :ok
    end
  end

  defp at_once(%{lane: :call, site_id: site_id}), do: Defaults.calls_at_once(site_id)
  defp at_once(%{site_id: site_id}), do: Defaults.steps_at_once(site_id)

  @doc """
  The step runs of `lane` that take a place of their site now: still `:running`, and no older than an attempt
  may be.
  """
  @spec out(MishkaAutomation.Engine.Lane.t(), DateTime.t()) :: Ash.Query.t()
  def out(lane, now \\ DateTime.utc_now()) do
    since = DateTime.add(now, -get().attempt_max, :second)

    Ash.Query.filter(
      MishkaAutomation.StepRun,
      state == :running and inserted_at >= ^since and lane == ^lane
    )
  end

  defp running(%{site_id: site_id, run_id: run_id, branch_id: branch_id, lane: lane}) do
    (lane || :work)
    |> out()
    |> Ash.aggregate!(
      [
        {:all, :count},
        {:own, :count, query: [filter: own(run_id, branch_id)]}
      ],
      tenant: site_id,
      context: %{private: %{ash_oban?: true}}
    )
  end

  defp own(run_id, nil), do: expr(run_id == ^run_id and is_nil(branch_id))
  defp own(_run_id, branch_id), do: expr(branch_id == ^branch_id)

  defp snoozed(job, running, limit) do
    :telemetry.execute(
      [:mishka_cms, :automation_engine, :snoozed],
      %{running: running, limit: limit},
      Map.take(job, [:site_id, :run_id, :branch_id, :lane])
    )

    {:error, AshOban.Errors.SnoozeJob.exception(snooze_for: @snooze_seconds)}
  end
end
