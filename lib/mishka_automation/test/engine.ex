# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Engine do
  @moduledoc """
  What engine tests share: running every queued job of the engine's queues, reading what a run
  left, and killing a run's job after its step acted.
  """

  require Ash.Query

  @doc """
  Runs every queued job of the engine's queues (`queues/0`), again and again, until a round runs
  none: a branch's end wakes its run, whose job may open another group. Scheduled jobs (a retry's
  backoff) run too when `scheduled: true`, or those due by a time it names, and the queues named in `except:` are left alone.
  """
  @spec drain(keyword()) :: :ok
  def drain(opts \\ []) do
    ran =
      for queue <- queues() -- Keyword.get(opts, :except, []) do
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
  steps, a group's branches and Knowledge's index (`oban_queues` in the app env).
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

  @doc """
  Puts `run` back to `running`, as a node that went down before the run's last write leaves it, and
  answers it: what the engine writes about a run it writes only while the run goes.
  """
  @spec going!(Ash.Resource.Record.t()) :: Ash.Resource.Record.t()
  def going!(run) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    id = Ecto.UUID.dump!(run.id)

    repo.query!(
      "UPDATE mishka_automation_runs SET state = 'running', finished_at = NULL WHERE id = $1",
      [id]
    )

    %{run | state: :running, finished_at: nil}
  end

  @doc """
  Runs the job of `run` (`MishkaAutomation.Engine.Advance.run/2` as `actor`) and kills it the
  moment its first step answered, before the engine writes that answer down: a crash after a step
  acted. Answers once the job is dead; the next `drain/0` runs the step again.
  """
  @spec crash_after_step(Ash.Resource.Record.t(), Ash.Resource.Record.t()) :: :ok
  def crash_after_step(run, actor) do
    test = self()
    handler = "automation-crash-#{inspect(test)}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms, :automation_piece, :stop],
        &__MODULE__.killed/4,
        test
      )

    {:ok, job} =
      Task.Supervisor.start_child(MishkaAutomation.Engine.Steps, fn ->
        MishkaAutomation.Engine.Advance.run(run, actor)
      end)

    watched = Process.monitor(job)

    receive do
      {:DOWN, ^watched, :process, ^job, :killed} -> :telemetry.detach(handler)
    end
  end

  @doc false
  def killed(_event, _measurements, _metadata, test) when test != self(),
    do: Process.exit(self(), :kill)

  def killed(_event, _measurements, _metadata, _test), do: :ok
end
