# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.MemoryNode do
  @moduledoc """
  Real nodes that run memory runs and nothing else (#159): each its own VM with the memory tree
  and the PubSub it speaks over, no database and no web. The suite's own node stays what it is: it
  drives them over their standard input (`call/3`), and they reach only each other.

      [one, two] = MemoryNode.start([:one, :two])
      MemoryNode.join(one, two)
      MemoryNode.call(one, :hold, [plan, 3, []])

  The functions with a `@doc false` run on such a node.
  """

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Admission, Cluster, Gate}

  @released [:mishka_cms, :automation_memory, :run, :released]

  @doc "Starts a node for each of `names`, alone, stopped when the test ends."
  @spec start([atom()]) :: [%{peer: pid(), node: node()}]
  def start(names) do
    run = System.unique_integer([:positive])

    for name <- names do
      {:ok, peer, node} =
        :peer.start(%{
          name: :"#{name}_#{run}_#{System.pid()}",
          host: ~c"127.0.0.1",
          longnames: true,
          connection: :standard_io,
          args: [
            ~c"-setcookie",
            ~c"memory",
            ~c"-connect_all",
            ~c"false",
            ~c"+S",
            ~c"1:1" | code_paths()
          ]
        })

      ExUnit.Callbacks.on_exit(fn -> stop(%{peer: peer}) end)
      :ok = :peer.call(peer, __MODULE__, :boot, [], 60_000)
      %{peer: peer, node: node}
    end
  end

  defp code_paths, do: Enum.flat_map(:code.get_path(), &[~c"-pa", &1])

  @doc "Runs the function `name` of this module on `node`."
  @spec call(%{peer: pid()}, atom(), [term()]) :: term()
  def call(%{peer: peer}, name, args \\ []),
    do: :peer.call(peer, __MODULE__, name, args, 30_000)

  @doc "Stops `node`, as a server that goes down. Nothing when it is gone already."
  @spec stop(%{peer: pid()}) :: :ok
  def stop(%{peer: peer}), do: if(Process.alive?(peer), do: :peer.stop(peer), else: :ok)

  @doc "Connects two nodes and waits until each shares its caps with the other."
  @spec join(map(), map()) :: :ok
  def join(one, two) do
    waits = for node <- [one, two], do: Task.async(fn -> call(node, :members, [2]) end)
    true = call(one, :connect, [two.node])
    for members <- Task.await_many(waits, 30_000), do: [_one, _two] = members
    :ok
  end

  @doc false
  def boot do
    here = self()
    Application.put_env(:mishka_automation, Memory.Keeper, flush: false, warm: false)
    {:ok, _apps} = Application.ensure_all_started([:telemetry, :phoenix_pubsub])

    # The tree is linked to a process of its own: the one of a call ends with its answer.
    spawn(fn ->
      {:ok, _pubsub} =
        Supervisor.start_link([{Phoenix.PubSub, name: MishkaCmsCore.PubSub}],
          strategy: :one_for_one
        )

      {:ok, _memory} = Memory.Supervisor.start_link([])
      send(here, :booted)
      Process.sleep(:infinity)
    end)

    receive do
      :booted -> :ok
    end
  end

  @doc false
  def connect(node), do: Node.connect(node)

  @doc false
  def members(count) do
    ref = :telemetry_test.attach_event_handlers(self(), [Cluster.event(:members)])
    now = Cluster.members()
    if length(now) == count, do: now, else: heard(ref, count)
  end

  defp heard(ref, count) do
    receive do
      {_event, ^ref, %{count: ^count}, %{members: members}} -> members
    end
  end

  @doc "On such a node: what a site's starts read of it, `limits` over room for a thousand."
  @spec gate(String.t(), map()) :: true
  def gate(site_id, limits) do
    row =
      Map.merge(
        %{
          state: :on,
          at_once: 1_000,
          per_second: 1_000,
          node: 1_000,
          max_run_ms: 60_000,
          max_delay_ms: 5_000,
          max_input_bytes: 65_536,
          heap_words: 10_000_000,
          script_ms: 1_000,
          script_mb: 16,
          blocks: [],
          off: MapSet.new(),
          lua?: false
        },
        limits
      )

    :ets.insert(Gate, {site_id, row, System.monotonic_time(:millisecond) + 600_000})
  end

  @doc "On such a node: starts `count` runs of `plan` that wait for `let_go/1`; each one's pid or refusal."
  @spec hold(MishkaAutomation.Memory.Plan.t(), pos_integer(), keyword()) :: [pid() | atom()]
  def hold(plan, count, opts \\ []) do
    sink = spawn(fn -> Process.sleep(:infinity) end)

    for _run <- 1..count do
      case Memory.start(plan, %{"answer" => "hold", "pid" => sink}, opts) do
        {:ok, %{pid: pid}} -> pid
        {:error, limit} -> limit
      end
    end
  end

  @doc "On such a node: ends the held runs `pids` and waits until their places are given back."
  @spec let_go([pid()]) :: :ok
  def let_go(pids) do
    ref = :telemetry_test.attach_event_handlers(self(), [@released])
    for pid <- pids, do: send(pid, :go)

    for pid <- pids do
      receive do
        {@released, ^ref, _in_flight, %{pid: ^pid}} -> :ok
      end
    end

    :telemetry.detach(ref)
  end

  @doc "On such a node: waits until `count` places of `key` are taken there, own runs' and lent ones."
  @spec settled(term(), non_neg_integer()) :: :ok
  def settled(key, count) do
    ref = :telemetry_test.attach_event_handlers(self(), [Cluster.event(:returned)])
    until(ref, key, count)
    :telemetry.detach(ref)
  end

  defp until(ref, key, count) do
    if Admission.in_flight(key) != count do
      receive do
        {_event, ^ref, _count, _key} -> until(ref, key, count)
      end
    end
  end

  @doc "On such a node: asks for `count` places of `key` within `cap` at the same time; how many it got."
  @spec race(tuple(), pos_integer(), String.t(), pos_integer()) :: non_neg_integer()
  def race(key, cap, site_id, count) do
    1..count
    |> Task.async_stream(fn _ask -> Admission.place(key, cap, site_id) end,
      max_concurrency: count,
      timeout: :infinity
    )
    |> Enum.count(&match?({:ok, {:ok, _place}}, &1))
  end

  @doc "On such a node: `Admission`'s function `name`."
  @spec admission(atom(), [term()]) :: term()
  def admission(name, args), do: apply(Admission, name, args)
end
