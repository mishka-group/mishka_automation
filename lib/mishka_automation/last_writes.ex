# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LastWrites do
  @moduledoc """
  Writes what this server still holds in memory as it stops, as at every deploy (ADR 0086).

  The CMS depends on Automation, so OTP stops the CMS first, and the repo with it: nothing
  Automation's own application does at its stop reaches the database. Of what the CMS starts, Oban
  runs Automation's queues, after the repo and so stopped before it. Oban says
  `[:oban, :queue, :shutdown]` in a process of each queue, once the queue's last job has ended,
  and waits for its handlers. `attach/0` adds one, so the CMS names nothing. There

    * the memory runs of a server that stops end first, within what is left of Oban's grace
      (`MishkaAutomation.Memory.drain/1`), on the queue `automation`, whose jobs are short;
    * at the same time the connections to the chat platforms end, for the next node to go on with
      (`MishkaAutomation.Channels.Sockets.leave/1`);
    * each queue then writes what is held: the calls turned away
      (`MishkaAutomation.Triggers.TurnedAway`), the chains stopped for their depth
      (`MishkaAutomation.Triggers.DeepStops`), the agent receipts
      (`MishkaAutomation.Receipts.Writer`), and the memory runs' samples, counts and uses of
      connections (`MishkaAutomation.Memory.Stats`, `MishkaAutomation.Memory.Connections`).

  What is held is taken as it is written, so the last queue writes only what its own jobs left,
  and nothing twice. A queue stopped while the server goes on writes too, and drains nothing.

  ## The order of the CMS's own processes

  A job at work as the server stops still reads settings, and so does a receipt as it is saved. The
  caches hold them, so they have to start before Oban, to be stopped after it, as
  `MishkaCmsCore.Supervision` says. A CMS that starts Oban first gets one warning in its log as it
  boots, with the line to move.
  """

  require Logger

  alias MishkaAutomation.Channels.Sockets
  alias MishkaAutomation.Engine.Restart
  alias MishkaAutomation.Memory
  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Triggers.{DeepStops, TurnedAway}
  alias MishkaCmsCore.Runtime.States.SettingsState

  @handler "mishka-automation-last-writes"
  @tasks MishkaAutomation.LastWrites.Tasks

  @doc "The `Task.Supervisor` of what is written last and of what follows from a write; the CMS's own is gone by then."
  @spec tasks() :: atom()
  def tasks, do: @tasks

  @doc "Adds the handler, once."
  @spec attach() :: :ok
  def attach do
    :telemetry.detach(@handler)

    :ok =
      :telemetry.attach_many(
        @handler,
        [[:oban, :supervisor, :init], [:oban, :queue, :shutdown]],
        &__MODULE__.handle/4,
        nil
      )
  end

  @doc false
  def handle([:oban, :supervisor, :init], _measurements, %{conf: conf, pid: oban}, _config) do
    if conf.queues != [] and before_caches?(oban) do
      Logger.warning(
        "Oban starts before the CMS's caches here, so at each stop its jobs lose their settings " <>
          "before they end. In your application's children, put " <>
          "MishkaCmsCore.Supervision.children(:caches) before Oban."
      )
    end
  end

  def handle([:oban, :queue, :shutdown], _measurements, %{conf: conf, queue: queue}, _config) do
    if queue == "automation" and server_stops?() do
      # `write/0` waits for it.
      Task.Supervisor.start_child(@tasks, &Sockets.leave/0)
      Memory.drain(Restart.left_ms(conf, queue, Memory.drain_ms()))
    end

    write()
  end

  # Oban says that it starts in a task of its own, so the supervisor above it answers once every
  # child has started; it names the newest first.
  defp before_caches?(oban) do
    with {:dictionary, dictionary} <- Process.info(oban, :dictionary),
         [parent | _above] <- dictionary[:"$ancestors"] do
      parent
      |> Supervisor.which_children()
      |> Enum.take_while(fn {_id, pid, _type, _modules} -> pid != oban end)
      |> List.keymember?(SettingsState, 0)
    else
      _alone -> false
    end
  end

  defp server_stops?, do: match?({:stopping, _provided}, :init.get_status())

  # Each in a task of its own: one that fails takes none of the others with it. A receipt that was
  # saved may start a workflow (`MishkaAutomation.Receipts.Finished`), which is waited for too.
  defp write do
    writes = [
      &TurnedAway.flush/0,
      &DeepStops.flush/0,
      &Writer.flush/0,
      &Memory.Stats.flush_samples/0,
      &Memory.Stats.flush/0,
      &Memory.Connections.flush/0
    ]

    @tasks
    |> Task.Supervisor.async_stream_nolink(writes, & &1.(),
      max_concurrency: length(writes),
      timeout: :infinity
    )
    |> Stream.run()

    for pid <- Task.Supervisor.children(@tasks), ref = Process.monitor(pid) do
      receive(do: ({:DOWN, ^ref, :process, ^pid, _reason} -> :ok))
    end
  end
end
