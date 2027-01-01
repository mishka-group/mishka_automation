# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Door do
  @moduledoc """
  The one way a job of a run or a branch comes in to walk (ADR 0101): its site has room for it
  (`MishkaAutomation.Engine.Limits.room/1`), and a job of the call lane takes its turn at the door of this server.

  Oban hands a free queue all it can take at once, so after a deploy a wide call lane starts hundreds of jobs in
  one moment. A call that waits costs the database nothing, but each one that starts asks it about a hundred
  times. So the starts stand a little apart: a job takes the next free start time and waits for it in place, with no
  connection and nothing written. An idle door costs nothing.

  How many start in a second is twice the connections of the repo (its `pool_size`), at least 5,
  or what a developer says:

      config :mishka_automation, engine: [call_starts_per_second: 50]

  Each server has its own door, as it has its own connections. The next free time is one cell of `:atomics`
  behind a persistent term (`open/0`, as the application starts), and no process.

  A site over its limit is asked first and never reaches the door, so it takes no turn from another site. It is
  asked again after a wait, when many of its jobs may have come in. A job whose server stops while it waits is put
  back, and nothing is said in its run's journal: nothing had begun.
  """

  alias AshOban.Errors.SnoozeJob
  alias MishkaAutomation.Engine.{Lane, Limits, Restart}
  alias MishkaAutomation.Settings.Defaults

  @term {__MODULE__, :next}
  @look 1_000
  @at_least 5

  @typedoc "The cell of the next free start time, in monotonic milliseconds."
  @type cell :: :atomics.atomics_ref()

  @doc "Makes this server's door, free from `time` on. `MishkaAutomation.Application` calls it once."
  @spec open(integer()) :: :ok
  def open(time \\ System.monotonic_time(:millisecond)),
    do: :persistent_term.put(@term, cell(time))

  @doc "When this server's door is free again, in monotonic milliseconds."
  @spec free_at() :: integer()
  def free_at, do: @term |> :persistent_term.get() |> :atomics.get(1)

  @doc "A door that is free from `time` on."
  @spec cell(integer()) :: cell()
  def cell(time) do
    cell = :atomics.new(1, signed: true)
    :ok = :atomics.put(cell, 1, time)
    cell
  end

  @doc """
  Lets the job of `job` in, whose queue is `queue` (nil for work no queue runs): `:ok`, or `{:error, snooze}`
  for a site with no room or a server that stops. `:lane` is the queue's.
  """
  @spec enter(map(), String.t() | nil) :: :ok | {:error, Exception.t()}
  def enter(job, queue) do
    job = Map.put(job, :lane, Lane.of_queue(queue))

    with :ok <- Limits.room(job), do: turn(job, queue)
  end

  defp turn(%{lane: :call} = job, queue) do
    now = now()

    case take(:persistent_term.get(@term), now, interval()) do
      ^now -> :ok
      slot -> slot |> wait(queue) |> waited(job)
    end
  end

  defp turn(_works, _queue), do: :ok

  defp waited(:ok, job), do: Limits.room(job)
  defp waited(:stops, _job), do: {:error, SnoozeJob.exception(snooze_for: 0)}

  # It looks once a second whether its server stops, as a job at work does.
  defp wait(slot, queue) do
    left = slot - now()

    cond do
      left <= 0 ->
        :ok

      Restart.stopping?(%{queue: queue}) ->
        :stops

      true ->
        left |> min(@look) |> Process.sleep()
        wait(slot, queue)
    end
  end

  @doc """
  Takes the next free start time of `cell` at `now`, with `interval` milliseconds to the one after it. No two
  callers get the same.

      iex> cell = MishkaAutomation.Engine.Door.cell(0)
      iex> for now <- [100, 100, 100, 400], do: MishkaAutomation.Engine.Door.take(cell, now, 50)
      [100, 150, 200, 400]
  """
  @spec take(cell(), integer(), pos_integer()) :: integer()
  def take(cell, now, interval), do: cell |> :atomics.get(1) |> take(cell, now, interval)

  defp take(next, cell, now, interval) do
    slot = max(now, next)

    case :atomics.compare_exchange(cell, 1, next, slot + interval) do
      :ok -> slot
      moved -> take(moved, cell, now, interval)
    end
  end

  @doc "How far apart two starts stand on this server, in milliseconds."
  @spec interval() :: pos_integer()
  def interval, do: max(div(1_000, per_second()), 1)

  @doc "How many jobs of the call lane this server starts in a second."
  @spec per_second() :: pos_integer()
  def per_second do
    case Defaults.get().engine.call_starts_per_second do
      rate when is_integer(rate) and rate > 0 -> rate
      _unset -> max(2 * Defaults.connections(), @at_least)
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
