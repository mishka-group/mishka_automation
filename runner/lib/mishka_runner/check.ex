# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Check do
  @moduledoc """
  One round of checks at work: it runs them in a process of its own (`MishkaRunner.Check.Run`) and
  tells the site after each one. A report holds everything so far, so one that is sent twice adds
  nothing, and one that is lost is made good by the next.

  It keeps the signed work and the last report in the folder `check` of the task. A runner that starts
  again runs an unfinished round from its beginning, since a check leaves nothing to go on with, and
  sends the report of a finished one. The folder goes when the site took the end.
  """

  use GenServer, restart: :transient

  require Logger

  alias MishkaRunner.{Box, Check, Envelope, Home, Session, Site, Workspace}

  defstruct [:shared, :folder, :work, :body, :until, :report, :running, :sending, :flush, :wait]

  @type kept :: %{body: String.t(), until: integer(), report: map()}

  @doc "The folder of the checks of `task` in `home`."
  @spec folder(String.t(), String.t()) :: String.t()
  def folder(home, task), do: Path.join(Session.folder(home, task), "check")

  @doc "The name its boxes are found by."
  @spec name(String.t()) :: String.t()
  def name(task), do: "check-#{task}"

  @doc "Keeps new `work` in its folder, ended at once when `refused` says why."
  @spec keep(Check.Work.t(), String.t(), String.t(), String.t() | nil) :: :ok
  def keep(work, body, home, refused) do
    write(folder(home, work.task), %{
      body: body,
      until: now() + work.minutes * 60,
      report: %{
        "task" => work.task,
        "attempt" => work.attempt,
        "round" => work.round,
        "tree" => nil,
        "commits" => 0,
        "checks" => [],
        "ended" => refused && "no_result",
        "why" => refused
      }
    })
  end

  defp write(folder, kept), do: Home.write!(Path.join(folder, "kept"), kept)

  @doc "Whether checks are kept in `folder`."
  @spec kept?(String.t()) :: boolean()
  def kept?(folder), do: File.exists?(Path.join(folder, "kept"))

  @doc "Runs the checks kept for `task`, or tells how they ended."
  @spec start_link({Session.shared(), String.t()}) :: GenServer.on_start()
  def start_link({_shared, task} = arg),
    do: GenServer.start_link(__MODULE__, arg, name: via(task))

  defp via(task), do: {:via, Registry, {MishkaRunner.Checks, task}}

  @doc "Ends the checks of `task`, for the reason `why`."
  @spec stop(String.t(), String.t()) :: :ok
  def stop(task, why), do: GenServer.cast(via(task), {:stop, why})

  @doc "The checks at work: the task of each, its attempt, its round and whether it ended."
  @spec all() :: [
          %{task: String.t(), attempt: pos_integer(), round: pos_integer(), ended?: boolean()}
        ]
  def all do
    for {task, {attempt, round, ended?}} <-
          Registry.select(MishkaRunner.Checks, [{{:"$1", :_, :"$2"}, [], [{{:"$1", :"$2"}}]}]),
        do: %{task: task, attempt: attempt, round: round, ended?: ended?}
  end

  @impl true
  def init({shared, task}) do
    folder = folder(shared.home, task)

    {:ok, %{"body" => body, "until" => until, "report" => report}} =
      Home.read(Path.join(folder, "kept"))

    {:ok, work} = Envelope.read(body)

    check = %__MODULE__{
      shared: shared,
      folder: folder,
      work: work,
      body: body,
      until: until,
      report: report
    }

    {:ok, listed(check), {:continue, :begin}}
  end

  defp listed(%{work: work, report: report} = check) do
    value = {work.attempt, work.round, report["ended"] != nil}
    Registry.update_value(MishkaRunner.Checks, work.task, fn _before -> value end)
    check
  end

  @impl true
  def handle_continue(:begin, %{report: %{"ended" => ended}} = check) when is_binary(ended),
    do: {:noreply, tell(check)}

  def handle_continue(:begin, %{work: work} = check) do
    case Box.all()[work.box] do
      nil ->
        {:noreply, over(check, "no_result", "This machine does not have the box it asks for.")}

      box ->
        {:noreply, begin(check, box)}
    end
  end

  defp begin(check, box) do
    me = self()

    job = %{
      work: check.work,
      shared: check.shared,
      name: name(check.work.task),
      box: box,
      wrap: &GenServer.call(me, {:wrap, box, &1, &2}, :infinity),
      folder: check.folder,
      until: check.until,
      tell: &send(me, {:so_far, &1})
    }

    %{check | running: Task.async(Check.Run, :run, [job])}
  end

  # The box of a step is made here and not in the run, which a stop kills: so a stop never comes between a
  # box that is being made and the clearing.
  @impl true
  def handle_call({:wrap, box, command, place}, {pid, _tag}, %{running: %Task{pid: pid}} = check),
    do: {:reply, box.wrap(command, place), check}

  # Asked by a run that was ended meanwhile.
  def handle_call({:wrap, _box, _command, _place}, _from, check), do: {:noreply, check}

  @impl true
  def handle_cast({:stop, _why}, %{running: nil} = check), do: {:noreply, check}

  def handle_cast({:stop, why}, %{running: running} = check) do
    Task.shutdown(running, :brutal_kill)
    Box.known()[check.work.box].clear(check.shared.owner, name(check.work.task))
    {:noreply, over(%{check | running: nil}, "stopped", why)}
  end

  @impl true
  def handle_info({:so_far, told}, %{running: %Task{}} = check),
    do: {:noreply, known(check, told)}

  def handle_info({ref, %{"ended" => ended} = told}, %{running: %Task{ref: ref}} = check) do
    Process.demonitor(ref, [:flush])
    new_check = %{check | running: nil, report: Map.merge(check.report, told)}
    {:noreply, over(new_check, ended, told["why"])}
  end

  def handle_info({ref, answer}, %{sending: {ref, report}} = check) do
    Process.demonitor(ref, [:flush])
    sent(answer, report, %{check | sending: nil})
  end

  def handle_info(:tell, check), do: {:noreply, tell(%{check | flush: nil})}

  # What a run that was stopped still told.
  def handle_info(_late, check), do: {:noreply, check}

  defp over(check, ended, why) do
    why = why && String.slice(why, 0, 500)
    check |> known(%{"ended" => ended, "why" => why}) |> listed()
  end

  defp known(check, more) do
    new_check = %{check | report: Map.merge(check.report, more)}
    write(check.folder, Map.take(new_check, [:body, :until, :report]))
    tell(new_check)
  end

  # One report is on its way at a time; the one after it holds all that came since.
  defp tell(%{sending: nil, flush: nil, shared: shared} = check) do
    sending = Task.async(Site, :checked, [shared.pairing, check.report, shared.http])
    %{check | sending: {sending.ref, check.report}}
  end

  defp tell(check), do: check

  defp sent({:ok, answer}, report, check) do
    with [_ | _] = orders <- answer["orders"], do: send(check.shared.loop, {:orders, orders})
    new_check = %{check | wait: nil}

    cond do
      report["ended"] -> {:stop, :normal, gone(new_check)}
      report != check.report -> {:noreply, later(new_check, check.shared.report_ms)}
      true -> {:noreply, new_check}
    end
  end

  defp sent({:error, :unpaired}, _report, check) do
    send(check.shared.loop, :unpaired)
    {:noreply, check}
  end

  defp sent({:error, why}, _report, check) do
    Logger.warning("A report of the checks of #{check.work.task} was not taken. #{why}")
    wait = Site.longer(check.wait, check.shared.retry_ms)
    {:noreply, later(%{check | wait: wait}, wait)}
  end

  defp later(check, ms), do: %{check | flush: Process.send_after(self(), :tell, ms)}

  defp gone(check) do
    Workspace.remove(check.folder)
    # The task's own folder too, when it held nothing else.
    File.rmdir(Path.dirname(check.folder))
    check
  end

  defp now, do: System.os_time(:second)
end
