# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Admission do
  @moduledoc """
  The back-pressure of memory runs (#142, ADR 0017): how many of a workflow's, a site's and this
  node's are in flight, and how many of a site's started this second. Taking a place is atomic and never
  waits: no process stands between a trigger and its run, and there is no queue. A full limit
  answers at once with its name.

  `take/4` counts one more start of the site this second, one more in flight for the workflow, the
  site and the node, and gives them back at once when that passed a limit:
  `{:error, :rate_limit}`, `:workflow_limit` (its own `memory_at_once`), `:site_limit` or
  `:node_limit`, or `:draining` while the node is closed for a deploy (`close/1`). The workflow's
  and site's counts and the seconds are rows of one ETS table (`:ets.update_counter/4`, whose keys appear at run time); the node's
  count, which every start touches, is an `:atomics` counter kept in a persistent term, beside
  the node's gate (1 while it is closed for a deploy).

  A run's place is given back by its watcher (`MishkaAutomation.Memory.Watcher`) when its task
  ends, however it ends: the caller writes the run down (`track/1`) and the watcher takes the row
  out on the task's `:DOWN` (`release/1`). A run never gives back its own place. A caller killed
  between taking a place and writing its run down leaves a note the Keeper finds each minute
  (`enter/3`, `reconcile/0`).

  On a cluster the workflow's cap, the site's and its starts a second hold for all the nodes
  together (#159): each is counted within this node's part of it
  (`MishkaAutomation.Memory.Cluster`), and past that part a place is borrowed of another node
  (`lend/5`). A borrowed place is counted there, and goes back when the run ends; the lender
  gives back the places of a node that is gone (`left/1`) and each minute those no run holds any
  more (`settle/0`). The node's own cap is always its own.

  Its tables and counter are made by `MishkaAutomation.Memory.Keeper` (`tables/0`), so they live
  as long as the runs they count: when the Keeper restarts, the runs restart with it and the
  counts start again from zero (`MishkaAutomation.Memory.Supervisor`).
  """

  alias MishkaAutomation.Memory.Cluster

  @table __MODULE__
  @runs MishkaAutomation.Memory.Admission.Runs
  @entering MishkaAutomation.Memory.Admission.Entering
  @reconciled [:mishka_cms, :automation_memory, :admission, :reconciled]
  @lent MishkaAutomation.Memory.Admission.Lent
  @settle_ms 60_000
  @atomics {__MODULE__, :node}
  @level [:mishka_cms, :automation_memory, :admission, :level]

  @typedoc "A workflow a place is taken for: its id and its own cap (`memory_at_once`), or nil."
  @type workflow :: {String.t(), pos_integer() | nil}

  @typedoc """
  The places of a start that another node lent it, by what they are counted under (`:workflow`,
  `:site`); empty on one node.
  """
  @type borrowed :: [{:workflow | :site, {node(), reference()}}]

  @typedoc """
  A run in flight, as its caller wrote it down: its task, the watcher partition that watches it,
  its site, workflow and version, its key, its deadline and when it started (monotonic
  milliseconds), its workflow's `limits.memory` (how its failures are kept), and the input when
  that keeps a failure's input.
  """
  @type run :: %{
          required(:pid) => pid(),
          required(:partition) => non_neg_integer(),
          required(:site_id) => String.t(),
          required(:workflow_id) => String.t(),
          required(:version_id) => String.t(),
          required(:key) => String.t(),
          required(:deadline) => integer(),
          required(:started) => integer(),
          required(:memory) => map(),
          required(:input) => map() | nil,
          optional(:seen) => {String.t(), String.t()} | nil,
          optional(:borrowed) => borrowed()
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
    :ets.new(@lent, [:named_table, :public, :set, write_concurrency: true])
    :persistent_term.put(@atomics, :atomics.new(2, signed: true))
    :ok
  end

  @doc """
  Takes a place as `take/4` does, for the calling process, and notes that it holds it until its
  run is written down (`entered/1`): `{:ok, note, borrowed}` or the limit that refused it. A caller killed
  between the two would hold its place for ever; the Keeper finds its note each minute and gives
  the place back (`reconcile/0`).
  """
  @spec enter(String.t(), workflow(), map()) ::
          {:ok, reference(), borrowed()} | {:error, atom()}
  def enter(site_id, {workflow_id, _cap} = workflow, limits) do
    note = make_ref()
    :ets.insert(@entering, {note, self(), site_id, workflow_id, :asking})

    case take(site_id, workflow, limits) do
      {:ok, borrowed} ->
        :ets.update_element(@entering, note, {5, {:taken, borrowed}})
        {:ok, note, borrowed}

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
      for {note, caller, site_id, workflow_id, taken} <- :ets.tab2list(@entering),
          not Process.alive?(caller),
          :ets.take(@entering, note) != [],
          {:taken, borrowed} <- [taken],
          do: {site_id, workflow_id, borrowed}

    Enum.each(gone, fn {site_id, workflow_id, borrowed} ->
      untake(site_id, workflow_id, borrowed)
    end)

    told(length(gone), gone |> Enum.map(&elem(&1, 0)) |> Enum.frequencies())
  end

  defp told(0, _sites), do: 0

  defp told(drift, sites) do
    :telemetry.execute(@reconciled, %{drift: drift}, %{sites: sites})
    drift
  end

  @doc """
  Takes one place for a run of `site_id`'s workflow `workflow` (`{id, its own cap or nil}`)
  within `limits` (a gate row, `MishkaAutomation.Memory.Gate`: `at_once`, `per_second`, `node`):
  `{:ok, borrowed}` with the places another node lent (none on one node), or which limit refused
  it. The most specific is asked first, each taken back on a refusal: the site's starts in the
  second `now`, the workflow's runs in flight (counted always, refused only past its cap), the
  site's, then the node's.
  """
  @spec take(String.t(), workflow(), map(), integer()) ::
          {:ok, borrowed()}
          | {:error, :draining | :rate_limit | :workflow_limit | :site_limit | :node_limit}
  def take(site_id, workflow, limits, now \\ System.system_time(:second))

  def take(site_id, {workflow_id, cap}, %{at_once: at_once, per_second: per_second} = limits, now) do
    asked = [
      {{:rate, site_id, now}, per_second, :rate_limit},
      {{:workflow, workflow_id}, cap, :workflow_limit},
      {{:site, site_id}, at_once, :site_limit}
    ]

    with :ok <- open_node(), do: places(asked, site_id, limits.node, [])
  end

  defp open_node, do: if(closed?(), do: {:error, :draining}, else: :ok)

  defp places([], _site_id, most, taken) do
    case :atomics.add_get(counter(), 1, 1) > most do
      true ->
        :atomics.sub(counter(), 1, 1)
        back(taken, :node_limit)

      false ->
        {:ok, for({{kind, _id}, {_node, _ref} = place} <- taken, do: {kind, place})}
    end
  end

  defp places([{key, cap, limit} | rest], site_id, most, taken) do
    case place(key, cap, site_id) do
      {:ok, place} -> places(rest, site_id, most, [{key, place} | taken])
      :full -> back(taken, limit)
    end
  end

  @doc """
  Takes one place of `key` within `cap` (nil for none): `{:ok, :here}` in this node's part of it,
  `{:ok, {node, ref}}` in another's, or `:full`. `site_id` is the key's site.
  """
  @spec place(tuple(), pos_integer() | nil, String.t()) ::
          {:ok, :here | {node(), reference()}} | :full
  def place(key, cap, site_id) do
    case own(key, cap, site_id) do
      true -> {:ok, :here}
      false -> Cluster.borrow(key, cap, site_id)
    end
  end

  defp own(key, nil, site_id), do: bump(key, 1, site_id) > 0

  defp own(key, cap, site_id) do
    case bump(key, 1, site_id) <= Cluster.share(cap, key) do
      true ->
        true

      false ->
        bump(key, -1, site_id)
        false
    end
  end

  defp bump(key, by, site_id \\ nil),
    do: :ets.update_counter(@table, key, {2, by}, {key, 0, site_id})

  defp back(taken, limit) do
    Enum.each(taken, fn
      {key, :here} -> bump(key, -1)
      {_key, lent} -> Cluster.give_back(lent)
    end)

    {:error, limit}
  end

  @doc """
  Another node, `borrower`, asks for a place of `key` in this node's part of `cap`: whether it has
  one. It is noted under `ref` until `returned/1`.
  """
  @spec lend(tuple(), pos_integer(), String.t(), node(), reference()) :: boolean()
  def lend(key, cap, site_id, borrower, ref) do
    lent? = own(key, cap, site_id)

    if lent? do
      :ets.insert(@lent, {ref, key, borrower, System.monotonic_time(:millisecond)})
      moved(:lent, key, borrower)
    end

    lent?
  end

  defp moved(name, key, borrower),
    do: :telemetry.execute(Cluster.event(name), %{count: 1}, %{key: key, borrower: borrower})

  @doc "The place lent under `ref` is free again. Said twice, it is given back once."
  @spec returned(reference()) :: :ok
  def returned(ref) do
    for {_ref, key, borrower, _at} <- :ets.take(@lent, ref) do
      bump(key, -1)
      moved(:returned, key, borrower)
    end

    :ok
  end

  @doc "The node `gone` left the cluster, and its runs with it: the places lent to it are free."
  @spec left(node()) :: :ok
  def left(gone) do
    @lent |> :ets.select([{{:"$1", :_, gone, :_}, [], [:"$1"]}]) |> Enum.each(&returned/1)
  end

  @doc """
  Asks each node this one lent places to more than a minute ago which of them a run still holds
  (`held/1`), and frees the others: a place whose answer or return was lost on the way. The
  Keeper runs it each minute, in a task.
  """
  @spec settle(non_neg_integer()) :: :ok
  def settle(older_ms \\ @settle_ms) do
    before = System.monotonic_time(:millisecond) - older_ms

    @lent
    |> :ets.select([{{:"$1", :_, :"$2", :"$3"}, [{:"=<", :"$3", before}], [{{:"$2", :"$1"}}]}])
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.each(fn {borrower, refs} ->
      case :rpc.call(borrower, __MODULE__, :held, [refs], 5_000) do
        held when is_list(held) -> Enum.each(refs -- held, &returned/1)
        {:badrpc, _reason} -> :ok
      end
    end)
  end

  @doc "Which of the borrowed places `refs` a run or a start of this node holds."
  @spec held([reference()]) :: [reference()]
  def held(refs) do
    running = :ets.select(@runs, [{{:_, :_, %{borrowed: :"$1"}}, [{:"=/=", :"$1", []}], [:"$1"]}])

    entering =
      for {_n, _pid, _s, _w, {:taken, borrowed}} <- :ets.tab2list(@entering), do: borrowed

    holding =
      for {_kind, {_node, ref}} <- Enum.concat(running ++ entering), into: MapSet.new(), do: ref

    Enum.filter(refs, &MapSet.member?(holding, &1))
  end

  @doc "Every node said `key` is full: `known_full?/1` for the next `ms`."
  @spec full(tuple(), pos_integer()) :: true
  def full(key, ms),
    do: :ets.insert(@table, {{:full, key}, System.monotonic_time(:millisecond) + ms, nil})

  @doc "Forgets what is known as full (`full/2`), so the next start asks the other nodes again."
  @spec drop_known() :: true
  def drop_known, do: :ets.match_delete(@table, {{:full, :_}, :_, :_})

  @doc "Whether every node said a moment ago that `key` is full (`full/2`)."
  @spec known_full?(tuple()) :: boolean()
  def known_full?(key) do
    case :ets.lookup(@table, {:full, key}) do
      [{_key, until, _site}] -> until > System.monotonic_time(:millisecond)
      [] -> false
    end
  end

  defp counter, do: :persistent_term.get(@atomics)

  @doc """
  Gives back a place of `site_id`'s workflow `workflow_id` that `take/4` gave: its `borrowed`
  ones to the nodes that lent them, the others here.
  """
  @spec untake(String.t(), String.t(), borrowed()) :: :ok
  def untake(site_id, workflow_id, borrowed \\ []) do
    for key <- [{:workflow, workflow_id}, {:site, site_id}] do
      case List.keyfind(borrowed, elem(key, 0), 0) do
        {_kind, lent} -> Cluster.give_back(lent)
        nil -> bump(key, -1)
      end
    end

    node_back()
  end

  # The node's place back; the last one of a closed node tells the drain's waiter (`close/1`).
  defp node_back do
    case :atomics.sub_get(counter(), 1, 1) do
      0 -> if closed?(), do: drained()
      _more -> :ok
    end

    :ok
  end

  defp drained do
    case :ets.lookup(@table, :drain) do
      [{:drain, waiter}] -> send(waiter, {__MODULE__, :drained})
      [] -> :ok
    end
  end

  @doc """
  Closes this node to new memory runs (a deploy, `MishkaAutomation.Memory.drain/1`): `take/4`
  refuses each start with `:draining` from now on, and the run that gives back the node's last
  place sends `waiter` `{MishkaAutomation.Memory.Admission, :drained}`.
  """
  @spec close(pid()) :: :ok
  def close(waiter) do
    :ets.insert(@table, {:drain, waiter})
    :atomics.put(counter(), 2, 1)
  end

  @doc """
  Closes this node to new memory runs with no one waiting for the drain: a master's "Stop taking
  memory runs on this node" (`MishkaAutomation.Memory.Control.on_node/2`). The runs in flight finish;
  `open/0` takes them again, and a restarted node is open.
  """
  @spec close() :: :ok
  def close, do: :atomics.put(counter(), 2, 1)

  @doc "The drain's waiter of `close/1` stopped waiting: no run tells it any more; the node stays closed."
  @spec waited() :: true
  def waited, do: :ets.delete(@table, :drain)

  @doc "Opens this node to memory runs again after `close/1`."
  @spec open() :: :ok
  def open do
    :atomics.put(counter(), 2, 0)
    :ets.delete(@table, :drain)
    :ok
  end

  @doc "Whether this node is closed to new memory runs (`close/1`)."
  @spec closed?() :: boolean()
  def closed?, do: :atomics.get(counter(), 2) == 1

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
        untake(run.site_id, run.workflow_id, Map.get(run, :borrowed, []))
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

  @doc """
  The tasks of this node's runs in flight of a site (`{:site, id}`), a workflow
  (`{:workflow, id}`) or every one (`:node`), each with its partition: `[{pid, partition}]`.
  """
  @spec tasks({:site | :workflow, String.t()} | :node) :: [{pid(), non_neg_integer()}]
  def tasks(:node), do: :ets.select(@runs, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])

  def tasks({:site, site_id}),
    do: :ets.select(@runs, [{{:"$1", :"$2", %{site_id: site_id}}, [], [{{:"$1", :"$2"}}]}])

  def tasks({:workflow, workflow_id}),
    do:
      :ets.select(@runs, [{{:"$1", :"$2", %{workflow_id: workflow_id}}, [], [{{:"$1", :"$2"}}]}])

  @doc """
  How many runs of `site_id` are in flight, or of the workflow with `{:workflow, id}`, or of this
  node with `:node`.
  """
  @spec in_flight(String.t() | {:workflow, String.t()} | :node) :: non_neg_integer()
  def in_flight(:node), do: max(:atomics.get(counter(), 1), 0)
  def in_flight({:workflow, _id} = key), do: count(key)
  def in_flight(site_id), do: count({:site, site_id})

  defp count(key) do
    case :ets.lookup(@table, key) do
      [row] -> max(elem(row, 1), 0)
      [] -> 0
    end
  end

  @doc """
  This node's runs in flight of each workflow that has any, by site:
  `%{site_id => %{workflow_id => count}}`. A workflow's row keeps its site from its first start.
  """
  @spec workflows() :: %{String.t() => %{String.t() => pos_integer()}}
  def workflows do
    @table
    |> :ets.select([
      {{{:workflow, :"$1"}, :"$2", :"$3"}, [{:>, :"$2", 0}], [{{:"$3", :"$1", :"$2"}}]}
    ])
    |> Enum.reduce(%{}, fn {site_id, workflow_id, count}, acc ->
      Map.update(acc, site_id, %{workflow_id => count}, &Map.put(&1, workflow_id, count))
    end)
  end

  @doc "The starts of `site_id` in the second `second` (the last full second by default)."
  @spec per_second(String.t(), integer()) :: non_neg_integer()
  def per_second(site_id, second \\ System.system_time(:second) - 1),
    do: count({:rate, site_id, second})

  @doc """
  Drops the start counts of seconds gone, the calls of minutes gone
  (`MishkaAutomation.Memory.Connections`) and what is no longer known as full, with the places of
  those lent. The Keeper calls it each second.
  """
  @spec drop_seconds() :: non_neg_integer()
  def drop_seconds do
    old = System.system_time(:second) - 2
    minute = div(old, 60)
    now = System.monotonic_time(:millisecond)

    :ets.select_delete(@lent, [
      {{:_, {:rate, :_, :"$1"}, :_, :_}, [{:<, :"$1", old}], [true]},
      {{:_, {:calls, :_, :"$1"}, :_, :_}, [{:<, :"$1", minute}], [true]}
    ])

    :ets.select_delete(@table, [
      {{{:rate, :_, :"$1"}, :_, :_}, [{:<, :"$1", old}], [true]},
      {{{:calls, :_, :"$1"}, :_, :_}, [{:<, :"$1", minute}], [true]},
      {{{:full, :_}, :"$1", :_}, [{:<, :"$1", now}], [true]}
    ])
  end

  @doc """
  Sends `[:mishka_cms, :automation_memory, :admission, :level]` with this node's runs in flight
  and each site's (`:sites`). The Keeper calls it each second.
  """
  @spec level() :: :ok
  def level do
    sites =
      for {{:site, site_id}, count, _site} <- :ets.tab2list(@table),
          count > 0,
          into: %{},
          do: {site_id, count}

    :telemetry.execute(@level, %{in_flight: in_flight(:node)}, %{sites: sites})
  end
end
