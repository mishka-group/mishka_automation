# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Admission do
  @moduledoc """
  The back-pressure of memory runs (#142, ADR 0017): how many of a site's and of this node's are
  in flight, and how many of a site's started this second. Taking a place is atomic and never
  waits: no process stands between a trigger and its run, and there is no queue. A full limit
  answers at once with its name.

  `take/3` counts one more start of the site this second, one more in flight for the site and
  one more for the node, and gives them back at once when that passed a limit:
  `{:error, :rate_limit}`, `:site_limit` or `:node_limit`. The site's counts and the seconds are
  rows of one ETS table (`:ets.update_counter/4`, whose keys appear at run time); the node's
  count, which every start touches, is an `:atomics` counter kept in a persistent term.

  A run's place is given back by its watcher (`MishkaAutomation.Memory.Watcher`) when its task
  ends, however it ends: the caller writes the run down (`track/1`) and the watcher takes the row
  out on the task's `:DOWN` (`release/1`). A run never gives back its own place.

  Its tables and counter are made by `MishkaAutomation.Memory.Keeper` (`tables/0`), so they live
  as long as the runs they count: when the Keeper restarts, the runs restart with it and the
  counts start again from zero (`MishkaAutomation.Memory.Supervisor`).
  """

  @table __MODULE__
  @runs MishkaAutomation.Memory.Admission.Runs
  @entering MishkaAutomation.Memory.Admission.Entering
  @reconciled [:mishka_cms, :automation_memory, :admission, :reconciled]
  @atomics {__MODULE__, :node}
  @level [:mishka_cms, :automation_memory, :admission, :level]

  @typedoc """
  A run in flight, as its caller wrote it down: its task, the watcher partition that watches it,
  its site, workflow and version, its key, its deadline and when it started (monotonic
  milliseconds), its workflow's `limits.memory` (how its failures are kept), and the input when
  that keeps a failure's input.
  """
  @type run :: %{
          pid: pid(),
          partition: non_neg_integer(),
          site_id: String.t(),
          workflow_id: String.t(),
          version_id: String.t(),
          key: String.t(),
          deadline: integer(),
          started: integer(),
          memory: map(),
          input: map() | nil
        }

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      read_concurrency: true
    ])

    :ets.new(@runs, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      decentralized_counters: false
    ])

    :ets.new(@entering, [:named_table, :public, :set, write_concurrency: true])
    :persistent_term.put(@atomics, :atomics.new(1, signed: true))
    :ok
  end

  @doc """
  Takes a place as `take/3` does, for the calling process, and notes that it holds it until its
  run is written down (`entered/1`): `{:ok, note}` or the limit that refused it. A caller killed
  between the two would hold its place for ever; the Keeper finds its note each minute and gives
  the place back (`reconcile/0`).
  """
  @spec enter(String.t(), map()) :: {:ok, reference()} | {:error, atom()}
  def enter(site_id, limits) do
    note = make_ref()
    :ets.insert(@entering, {note, self(), site_id, :asking})

    case take(site_id, limits) do
      :ok ->
        :ets.update_element(@entering, note, {4, :taken})
        {:ok, note}

      refused ->
        :ets.delete(@entering, note)
        refused
    end
  end

  @doc "The run of the place `note` noted is written down: the note goes."
  @spec entered(reference()) :: true
  def entered(note), do: :ets.delete(@entering, note)

  @doc """
  Gives back each place whose caller died between taking it and writing its run down, and tells
  `[:mishka_cms, :automation_memory, :admission, :reconciled]` with `%{drift: n}` and the
  metadata `sites` (each site's places given back) when there was any. The Keeper calls it each
  minute, so such a place is held for a minute at most. Answers how many it gave back.
  """
  @spec reconcile() :: non_neg_integer()
  def reconcile do
    gone =
      for {note, caller, site_id, taken} <- :ets.tab2list(@entering),
          not Process.alive?(caller),
          :ets.take(@entering, note) != [],
          taken == :taken,
          do: site_id

    Enum.each(gone, &untake/1)
    told(length(gone), Enum.frequencies(gone))
  end

  defp told(0, _sites), do: 0

  defp told(drift, sites) do
    :telemetry.execute(@reconciled, %{drift: drift}, %{sites: sites})
    drift
  end

  @doc """
  Takes one place for a run of `site_id` within `limits`
  (`MishkaAutomation.Settings.Defaults.memory/1`: `at_once`, `per_second`, `node`): `:ok`, or
  which limit refused it. `now` is the second it counts the start in.
  """
  @spec take(String.t(), map(), integer()) ::
          :ok | {:error, :site_limit | :node_limit | :rate_limit}
  def take(site_id, limits, now \\ System.system_time(:second))

  def take(site_id, %{at_once: at_once, per_second: per_second, node: node}, now) do
    second = {:rate, site_id, now}
    site = {:site, site_id}

    cond do
      bump(second, 1) > per_second ->
        back([second], {:error, :rate_limit})

      bump(site, 1) > at_once ->
        back([second, site], {:error, :site_limit})

      :atomics.add_get(counter(), 1, 1) > node ->
        :atomics.sub(counter(), 1, 1)
        back([second, site], {:error, :node_limit})

      true ->
        :ok
    end
  end

  defp bump(key, by), do: :ets.update_counter(@table, key, {2, by}, {key, 0})

  defp back(keys, refused) do
    Enum.each(keys, &bump(&1, -1))
    refused
  end

  defp counter, do: :persistent_term.get(@atomics)

  @doc "Gives back a place of `site_id` that `take/3` gave and no run took up."
  @spec untake(String.t()) :: :ok
  def untake(site_id) do
    bump({:site, site_id}, -1)
    :atomics.sub(counter(), 1, 1)
  end

  @doc "Writes down a run in flight (`t:run/0`), before its watcher is told."
  @spec track(run()) :: true
  def track(%{pid: pid, partition: partition} = run),
    do: :ets.insert(@runs, {pid, partition, run})

  @doc """
  Takes the run task `pid` out of the runs in flight and gives its place back, once: `{:ok, run}`
  for the one call that took the row, `:error` for any other.
  """
  @spec release(pid()) :: {:ok, run()} | :error
  def release(pid) do
    case :ets.take(@runs, pid) do
      [{^pid, _partition, run}] ->
        bump({:site, run.site_id}, -1)
        :atomics.sub(counter(), 1, 1)
        {:ok, run}

      [] ->
        :error
    end
  end

  @doc "The runs in flight a watcher of `partition` watches, as written down (`track/1`)."
  @spec watched(non_neg_integer()) :: [run()]
  def watched(partition),
    do: :ets.select(@runs, [{{:_, partition, :"$1"}, [], [:"$1"]}])

  @doc "The runs in flight on this node, of every site."
  @spec runs() :: [run()]
  def runs, do: :ets.select(@runs, [{{:_, :_, :"$1"}, [], [:"$1"]}])

  @doc "How many runs of `site_id` (or of this node, with `:node`) are in flight."
  @spec in_flight(String.t() | :node) :: non_neg_integer()
  def in_flight(:node), do: max(:atomics.get(counter(), 1), 0)

  def in_flight(site_id) do
    case :ets.lookup(@table, {:site, site_id}) do
      [{_key, count}] -> max(count, 0)
      [] -> 0
    end
  end

  @doc "Drops the start counts of seconds gone. The Keeper calls it each second."
  @spec drop_seconds() :: non_neg_integer()
  def drop_seconds do
    old = System.system_time(:second) - 2
    :ets.select_delete(@table, [{{{:rate, :_, :"$1"}, :_}, [{:<, :"$1", old}], [true]}])
  end

  @doc """
  Sends `[:mishka_cms, :automation_memory, :admission, :level]` with this node's runs in flight
  and each site's (`:sites`). The Keeper calls it each second.
  """
  @spec level() :: :ok
  def level do
    sites =
      for {{:site, site_id}, count} <- :ets.tab2list(@table),
          count > 0,
          into: %{},
          do: {site_id, count}

    :telemetry.execute(@level, %{in_flight: in_flight(:node)}, %{sites: sites})
  end
end
