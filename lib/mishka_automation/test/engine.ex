# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Engine do
  @moduledoc """
  What engine tests share: running every queued job of the engine's queues, and reading what a
  run left.
  """

  require Ash.Query

  @doc """
  Runs every queued job of the engine's queues (`queues/0`), again and again, until a round runs
  none: a branch's end wakes its run, whose job may open another group. Scheduled jobs (a retry's
  backoff) run too when `scheduled: true`.
  """
  @spec drain(keyword()) :: :ok
  def drain(opts \\ []) do
    ran =
      for queue <- queues() do
        %{success: success, failure: failure} =
          Oban.drain_queue(
            queue: queue,
            with_recursion: true,
            with_scheduled: Keyword.get(opts, :scheduled, false)
          )

        success + failure
      end

    if Enum.sum(ran) > 0, do: drain(opts), else: :ok
  end

  @doc """
  The engine's queues a drain runs, in the order it runs them: the housekeeping queue, a run's
  steps, a group's branches (`oban_queues` in the app env).
  """
  @spec queues() :: [atom()]
  def queues, do: Keyword.keys(Application.fetch_env!(:mishka_automation, :oban_queues))

  @doc """
  The step runs of `run` (`MishkaAutomation.StepRun`), in the order they began, read with `opts`
  (`actor`, `tenant`).
  """
  @spec step_runs(Ash.Resource.Record.t(), keyword()) :: [Ash.Resource.Record.t()]
  def step_runs(run, opts) do
    MishkaAutomation.StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts)
  end
end
