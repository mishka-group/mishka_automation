# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Watcher do
  @moduledoc """
  Gives a memory run's place back when its task ends, however it ends (#142, ADR 0017). One a
  scheduler, under `MishkaAutomation.Memory.Watch`, a `PartitionSupervisor`; a run is watched by
  the partition its caller picked.

  The caller writes the run down (`MishkaAutomation.Memory.Admission.track/1`) and sends its
  watcher `{:watch, pid, deadline}`, a plain message. The watcher monitors the task and sets one
  timer for its deadline:

    * at the deadline it asks the task to stop (`{:shutdown, :timeout}`), and kills it a second
      later if it still runs (a step that traps exits);
    * on the task's `:DOWN` it takes the run out of the table, which gives its place back
      (`MishkaAutomation.Memory.Admission.release/1`), cancels the timer and tells
      `[:mishka_cms, :automation_memory, :run, :released]` with `%{in_flight: n}` (the node's)
      and `:site_id`, `:workflow_id`, `:run_key`, `:pid` and `:reason`: `:normal`, `:crashed` (a step
      raised, or the task passed its memory), `:timeout`, `:cancelled` or `:shutdown`.

  A run that ended by itself counted its outcome and, as its last act, told its watcher
  (`ended/1`), so one that ended before its watcher could monitor it (`:DOWN` with `:noproc`) is
  not taken for a crash. One that did not is counted here, by its reason, and kept among its
  workflow's last failures (`MishkaAutomation.Memory.Stats`), so a crash or a kill is never
  missed. A watcher that restarts reads the runs of its partition from
  the table and monitors them again: a task already gone answers `:DOWN` at once.
  """

  use GenServer
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory.{Admission, Stats}

  @watch MishkaAutomation.Memory.Watch
  @released [:mishka_cms, :automation_memory, :run, :released]
  @kill_after 1_000

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc """
  The watcher of `partition`, which a run of that partition tells when it ended by itself
  (`ended/1`).
  """
  @spec of(non_neg_integer()) :: pid()
  def of(partition), do: GenServer.whereis({:via, PartitionSupervisor, {@watch, partition}})

  @doc """
  Asks `watcher` to stop its run `pid` with `{:shutdown, :cancelled}` and count it as
  `:cancelled`, even when the run ended before the watcher could monitor it (a `:DOWN` with
  `:noproc`). A run already given back is left alone.
  """
  @spec cancel(pid(), pid()) :: {:cancel, pid()}
  def cancel(watcher, pid), do: send(watcher, {:cancel, pid})

  @doc """
  Watches the run task `pid` of `run` (`t:MishkaAutomation.Memory.Admission.run/0`): writes it
  down and tells `watcher`. Called by the run's caller, once the task started.
  """
  @spec watch(pid(), Admission.run()) :: :ok
  def watch(watcher, %{pid: pid, deadline: deadline} = run) do
    Admission.track(run)
    send(watcher, {:watch, pid, deadline})
    :ok
  end

  @doc """
  Tells `watcher` the calling run ended by itself and counted its outcome. The run's last act: a
  run whose task ended before its watcher could monitor it is then not taken for a crash.
  """
  @spec ended(pid()) :: :ok
  def ended(watcher) do
    send(watcher, {:ended, self()})
    :ok
  end

  @impl true
  def init(opts) do
    Process.flag(:message_queue_data, :off_heap)
    partition = Keyword.fetch!(opts, :partition)

    watched =
      partition
      |> Admission.watched()
      |> Map.new(fn run -> {run.pid, watching(run.pid, run.deadline)} end)

    {:ok, %{watched: watched, ending: MapSet.new(), ended: MapSet.new(), cancelled: MapSet.new()}}
  end

  @impl true
  def handle_info({:watch, pid, deadline}, state) do
    {:noreply, %{state | watched: Map.put(state.watched, pid, watching(pid, deadline))}}
  end

  def handle_info({:cancel, pid}, state) do
    case Map.has_key?(state.watched, pid) or Process.alive?(pid) do
      true ->
        Process.exit(pid, {:shutdown, :cancelled})
        {:noreply, %{state | cancelled: MapSet.put(state.cancelled, pid)}}

      false ->
        {:noreply, state}
    end
  end

  def handle_info({:ended, pid}, state),
    do: {:noreply, %{state | ended: MapSet.put(state.ended, pid)}}

  def handle_info({:deadline, pid}, state) when is_map_key(state.watched, pid) do
    Process.exit(pid, {:shutdown, :timeout})
    Process.send_after(self(), {:kill, pid}, @kill_after)
    {:noreply, %{state | ending: MapSet.put(state.ending, pid)}}
  end

  def handle_info({:kill, pid}, state) do
    if Map.has_key?(state.watched, pid), do: Process.exit(pid, :kill)
    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, pid, reason}, state) do
    {timer, watched} = Map.pop(state.watched, pid)
    if timer, do: Process.cancel_timer(timer)

    why =
      cond do
        MapSet.member?(state.ended, pid) -> :normal
        MapSet.member?(state.cancelled, pid) -> :cancelled
        true -> why(reason, MapSet.member?(state.ending, pid))
      end

    released(Admission.release(pid), why)

    {:noreply,
     %{
       state
       | watched: watched,
         ending: MapSet.delete(state.ending, pid),
         ended: MapSet.delete(state.ended, pid),
         cancelled: MapSet.delete(state.cancelled, pid)
     }}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp watching(pid, deadline) do
    Process.monitor(pid)
    Process.send_after(self(), {:deadline, pid}, max(deadline - now(), 0))
  end

  defp now, do: System.monotonic_time(:millisecond)

  @doc false
  @spec why(term(), boolean()) :: :normal | :crashed | :timeout | :cancelled | :shutdown
  def why(:normal, _timed_out?), do: :normal
  def why(_reason, true), do: :timeout
  def why({:shutdown, :timeout}, _timed_out?), do: :timeout
  def why({:shutdown, :cancelled}, _timed_out?), do: :cancelled
  def why(:shutdown, _timed_out?), do: :shutdown
  def why({:shutdown, _why}, _timed_out?), do: :shutdown
  def why(_crashed_or_gone, _timed_out?), do: :crashed

  defp released(:error, _why), do: :ok

  defp released({:ok, run}, why) do
    counted(why, run)

    :telemetry.execute(@released, %{in_flight: Admission.in_flight(:node)}, %{
      site_id: run.site_id,
      workflow_id: run.workflow_id,
      run_key: run.key,
      pid: run.pid,
      reason: why
    })
  end

  defp counted(why, _run) when why in [:normal, :shutdown], do: :ok

  defp counted(why, run) do
    MishkaAutomation.Memory.Triggers.unsee(run[:seen])
    Stats.count(run, why, now() - run.started)
    Stats.failed(run, why, %{step: nil, error: sentence(why)}, run)
  end

  defp sentence(:crashed),
    do:
      gettext(
        "The run stopped: a step failed in a way it could not answer, or it used too much memory."
      )

  defp sentence(:timeout), do: gettext("The run took longer than it may, so it was stopped.")
  defp sentence(:cancelled), do: gettext("The run was cancelled.")
end
