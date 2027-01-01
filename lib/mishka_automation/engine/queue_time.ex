# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.QueueTime do
  @moduledoc """
  How long each job of an Automation queue waited for a slot (`MishkaAutomation.Engine`,
  "Queues"): from the time it was due (`scheduled_at`) to the time a queue started it
  (`attempted_at`), read from Oban's own `[:oban, :job, :start]` event as the core's activity
  source reads it (`MishkaCmsCore.Activity.Sources.Oban.attach/0`). No process: `attach/0` adds a
  telemetry handler that runs in the job's own process. A long wait on `automation` means the
  engine's clock is late; on `automation_runs`, that steps wait for each other; on
  `automation_calls`, that more agents think than the server lets.

  `behind/2` asks the other way round: how long the first job in line of a queue waits now.

  ## Telemetry

  `[:mishka_cms, :automation_queue, :waited]` as a job of one of the extension's queues starts, with the measurement `:wait` (milliseconds) and the metadata
  `:queue` (an atom), `:worker` and `:attempt`.
  """

  import Ecto.Query, only: [from: 2]

  @handler "mishka-automation-queue-time"

  @doc "Adds the handler, once; the queues are the ones the extension declares (`oban_queues`)."
  @spec attach() :: :ok
  def attach do
    :telemetry.detach(@handler)

    queues =
      :mishka_automation
      |> Application.fetch_env!(:oban_queues)
      |> Map.new(fn {queue, _limit} -> {Atom.to_string(queue), queue} end)

    :ok = :telemetry.attach(@handler, [:oban, :job, :start], &__MODULE__.handle/4, queues)
  end

  @doc """
  How many milliseconds the job of `queue` that is due the longest has waited at `now` for a free place on any
  server; 0 with none in line. One query, by Oban's own index.
  """
  @spec behind(atom(), DateTime.t()) :: non_neg_integer()
  def behind(queue, now \\ DateTime.utc_now()) do
    from(j in Oban.Job,
      where: j.queue == ^Atom.to_string(queue) and j.state == "available",
      select: min(j.scheduled_at)
    )
    |> MishkaAutomation.Repo.one()
    |> case do
      nil -> 0
      due -> max(DateTime.diff(now, due, :millisecond), 0)
    end
  end

  @doc false
  def handle(_event, _measurements, %{job: %{queue: queue} = job}, queues)
      when is_map_key(queues, queue) do
    :telemetry.execute(
      [:mishka_cms, :automation_queue, :waited],
      %{wait: waited(job)},
      %{queue: Map.fetch!(queues, queue), worker: job.worker, attempt: job.attempt}
    )
  end

  def handle(_event, _measurements, _metadata, _queues), do: :ok

  defp waited(%{attempted_at: %DateTime{} = started, scheduled_at: %DateTime{} = due}),
    do: max(DateTime.diff(started, due, :millisecond), 0)

  defp waited(_job), do: 0
end
