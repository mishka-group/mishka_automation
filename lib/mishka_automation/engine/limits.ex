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

  ## Telemetry

  `[:mishka_cms, :automation_engine, :unsafe_limits]` when `check/1` refuses, with `:reason`.
  """

  alias MishkaAutomation.Settings.Defaults

  @rescue_after_seconds 1800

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
end
