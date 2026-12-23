# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Nodes do
  @moduledoc """
  Every node's memory-run numbers (#142, ADR 0017), for the Control room's Nodes tab. Each second
  each node's `MishkaAutomation.Memory.Keeper` sends its own on `topic/0` (`publish/1`):

      %{
        node: :"a@host",
        in_flight: 12,        # its runs in flight, of every site
        cap: 10_000,          # the most it holds at once (`MishkaAutomation.Memory.NodeCap`)
        per_second: 40,       # its starts in the last full second
        refused: 3,           # refused since its last flush (at most a minute)
        schedulers: 8,        # schedulers online
        plans: 5,             # live plans it keeps
        closed?: false        # whether it stopped taking memory runs
      }

  and every Keeper keeps each node's last in a table of its own node (`heard/1`), so any process
  reads the cluster's nodes with one ETS select (`list/0`), a node not heard for five seconds
  left out. It reads no setting: the Keeper sends it each second, even while the settings are
  not up. The Keeper writes it; a master's press on a node also marks that node's own row at
  once (`closed/1`).
  """

  alias MishkaAutomation.Memory.{Admission, NodeCap, Plan, Stats}

  @table __MODULE__
  @topic "automation:memory:nodes"
  @stale_ms 5_000
  @known_ms 60_000

  @typedoc "A node's numbers."
  @type level :: %{
          node: node(),
          in_flight: non_neg_integer(),
          cap: pos_integer(),
          per_second: non_neg_integer(),
          refused: non_neg_integer(),
          schedulers: pos_integer(),
          plans: non_neg_integer(),
          closed?: boolean()
        }

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ok
  end

  @doc "The topic each node's numbers are sent on, as `{:automation_memory_node, level}`."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc "Sends this node's numbers; `busy` are the sites `MishkaAutomation.Memory.Level.publish/1` sent."
  @spec publish(MapSet.t(String.t())) :: :ok
  def publish(busy) do
    Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, @topic, {:automation_memory_node, level(busy)})
  end

  @doc "This node's numbers now; `busy` are the sites with runs in flight or counts."
  @spec level(Enumerable.t()) :: level()
  def level(busy) do
    second = System.system_time(:second) - 1

    %{
      node: node(),
      in_flight: Admission.in_flight(:node),
      cap: NodeCap.get(),
      per_second: Enum.reduce(busy, 0, &(Admission.per_second(&1, second) + &2)),
      refused: refused(),
      schedulers: :erlang.system_info(:schedulers_online),
      plans: Plan.count(),
      closed?: Admission.closed?()
    }
  end

  defp refused do
    Enum.reduce(Stats.by_site(), 0, fn {_site_id, workflows}, sum ->
      Enum.reduce(workflows, sum, fn {_workflow_id, counts}, inner ->
        inner + Map.get(counts, :refused, 0)
      end)
    end)
  end

  @doc "Keeps a node's numbers as heard (the Keeper calls it)."
  @spec heard(level()) :: true
  def heard(%{node: node} = level),
    do: :ets.insert(@table, {node, System.monotonic_time(:millisecond), level})

  @doc """
  Marks this node's kept numbers as taking memory runs or not, at once, after a master's press
  (`MishkaAutomation.Memory.Control.on_node/2`), so a page reads the press before the next second.
  """
  @spec closed(boolean()) :: boolean()
  def closed(closed?) do
    case :ets.lookup(@table, node()) do
      [{node, at, level}] -> :ets.insert(@table, {node, at, %{level | closed?: closed?}})
      [] -> false
    end
  end

  @doc "Whether the Keeper of `node` was heard since it joined, within the last minute."
  @spec known?(node()) :: boolean()
  def known?(node) do
    since = System.monotonic_time(:millisecond) - @known_ms

    case :ets.lookup(@table, node) do
      [{^node, at, _level}] -> at >= since
      [] -> false
    end
  end

  @doc "Tells `node`, which just joined, this node's numbers, without waiting for the next second."
  @spec greet(node(), MapSet.t(String.t())) :: :ok
  def greet(node, busy) do
    send({MishkaAutomation.Memory.Keeper, node}, {:automation_memory_node, level(busy)})
    :ok
  end

  @doc "Forgets the numbers of `node`, which left."
  @spec left(node()) :: true
  def left(node), do: :ets.delete(@table, node)

  @doc "Every node heard in the last five seconds, by name."
  @spec list() :: [level()]
  def list do
    since = System.monotonic_time(:millisecond) - @stale_ms

    @table
    |> :ets.select([{{:_, :"$1", :"$2"}, [{:>=, :"$1", since}], [:"$2"]}])
    |> Enum.sort_by(&to_string(&1.node))
  end

  @doc "The numbers of `node`, when heard in the last five seconds."
  @spec get(node()) :: level() | nil
  def get(node) do
    since = System.monotonic_time(:millisecond) - @stale_ms

    case :ets.lookup(@table, node) do
      [{^node, at, level}] when at >= since -> level
      _none -> nil
    end
  end
end
