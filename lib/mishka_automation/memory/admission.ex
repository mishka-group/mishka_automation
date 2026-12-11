# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Admission do
  @moduledoc """
  The back-pressure of memory runs (#142): how many of a site's and of this node's are in flight,
  and how many of a site's started this second, counted in one public ETS table with
  `:ets.update_counter/4`. Taking a place is atomic and never waits: no process stands between a
  trigger and its run.

  `take/2` counts one more for the site and the node and one more start this second, and gives
  the place back at once when that passed a limit: `{:error, :site_limit}`, `:node_limit` or
  `:rate_limit`. A run gives its place back when it ends (`release/1`, in its task's `after`).

  ## The process

  This module's process only owns the tables (made in `init/1`) and keeps them true: it takes no
  call. Every second it

    * kills a run past its deadline, which then gives no place back itself;
    * gives back the place of a run whose task is gone without its `after` (killed from outside),
      read from the table of runs in flight (`track/3`);
    * drops the start counts of seconds gone;
    * sends `[:mishka_cms, :automation_memory, :admission, :level]` with `in_flight` and the
      metadata `sites`, each site's in flight.

  It also owns the tables of `MishkaAutomation.Memory.Stats`: every second it hands the samples
  waiting to be written to `MishkaAutomation.Memory.Stats.flush_samples/0`, and every minute
  the counts to `MishkaAutomation.Memory.Stats.flush/0`, each in a task of its own. With
  `flush: false` in its config (`config :mishka_automation, MishkaAutomation.Memory.Admission`)
  it writes neither and a caller flushes them itself: the test suite, whose database a process of
  its own may not reach.
  """

  use GenServer

  alias MishkaAutomation.Memory.Stats

  @table __MODULE__
  @runs MishkaAutomation.Memory.Admission.Runs
  @node :node
  @tick 1_000
  @flush 60_000
  @level [:mishka_cms, :automation_memory, :admission, :level]

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      read_concurrency: true
    ])

    :ets.new(@runs, [:named_table, :public, :set, write_concurrency: true])
    :ok = Stats.tables()
    flush? = Keyword.get(Application.get_env(:mishka_automation, __MODULE__, []), :flush, true)
    Process.send_after(self(), :tick, @tick)
    if flush?, do: Process.send_after(self(), :flush, @flush)
    {:ok, %{flush?: flush?}}
  end

  @doc """
  Takes one place for a run of `site_id` within `limits` (`MishkaAutomation.Settings.Defaults.memory/1`:
  `at_once`, `per_second`, `node`): `:ok`, or which limit refused it. `now` is the second it
  counts the start in.
  """
  @spec take(String.t(), map(), integer()) ::
          :ok | {:error, :site_limit | :node_limit | :rate_limit}
  def take(site_id, limits, now \\ System.system_time(:second))

  def take(site_id, %{at_once: at_once, per_second: per_second, node: node}, now) do
    second = {:rate, site_id, now}

    cond do
      bump(second, 1) > per_second ->
        back([second], {:error, :rate_limit})

      bump({:site, site_id}, 1) > at_once ->
        back([second, {:site, site_id}], {:error, :site_limit})

      bump(@node, 1) > node ->
        back([second, {:site, site_id}, @node], {:error, :node_limit})

      true ->
        :ok
    end
  end

  defp bump(key, by), do: :ets.update_counter(@table, key, {2, by}, {key, 0})

  defp back(keys, refused) do
    Enum.each(keys, &bump(&1, -1))
    refused
  end

  @doc """
  Gives back the place a run of `site_id` took, for a run that never started its task (its start
  failed after `take/2`).
  """
  @spec release(String.t()) :: :ok
  def release(site_id) do
    bump({:site, site_id}, -1)
    bump(@node, -1)
    :ok
  end

  @doc """
  Writes down the run task `pid` of `site_id` and the monotonic millisecond it must end by, so
  the place of a task killed from outside is given back and one past its time is killed.
  """
  @spec track(pid(), String.t(), integer()) :: true
  def track(pid, site_id, deadline), do: :ets.insert(@runs, {pid, site_id, deadline})

  @doc """
  Gives back the place of the run task `pid`, once: its own `after` and the sweep both call it,
  and only the one that takes its row out of the table gives the place back.
  """
  @spec ended(pid()) :: :ok
  def ended(pid) do
    case :ets.take(@runs, pid) do
      [{^pid, site_id, _deadline}] -> release(site_id)
      [] -> :ok
    end
  end

  @doc "How many runs of `site_id` (or of this node, with `:node`) are in flight."
  @spec in_flight(String.t() | :node) :: non_neg_integer()
  def in_flight(:node), do: counter(@node)
  def in_flight(site_id), do: counter({:site, site_id})

  defp counter(key) do
    case :ets.lookup(@table, key) do
      [{^key, count}] -> max(count, 0)
      [] -> 0
    end
  end

  @doc """
  Puts the counts right now: kills a run past its deadline and gives back the place of every run
  whose task is gone. The process does it every second; a test calls it to wait for nothing.
  """
  @spec sweep() :: :ok
  def sweep do
    now = System.monotonic_time(:millisecond)

    for {pid, _site_id, deadline} <- :ets.tab2list(@runs) do
      cond do
        not Process.alive?(pid) ->
          ended(pid)

        deadline < now ->
          Process.exit(pid, :kill)

        true ->
          :ok
      end
    end

    old = System.system_time(:second) - 2
    :ets.select_delete(@table, [{{{:rate, :_, :"$1"}, :_}, [{:<, :"$1", old}], [true]}])
    :ok
  end

  @impl true
  def handle_info(:tick, state) do
    sweep()
    level()
    samples(state.flush? and Stats.samples?())
    Process.send_after(self(), :tick, @tick)
    {:noreply, state}
  end

  def handle_info(:flush, state) do
    _task = Task.start(&Stats.flush/0)
    Process.send_after(self(), :flush, @flush)
    {:noreply, state}
  end

  defp samples(true), do: Task.start(&Stats.flush_samples/0)
  defp samples(false), do: :ok

  defp level do
    sites =
      for {{:site, site_id}, count} <- :ets.tab2list(@table),
          count > 0,
          into: %{},
          do: {site_id, count}

    :telemetry.execute(@level, %{in_flight: in_flight(:node)}, %{sites: sites})
  end
end
