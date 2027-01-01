# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Keeper do
  @moduledoc """
  The owner of memory runs' tables on this node (#142, ADR 0017), first child of
  `MishkaAutomation.Memory.Supervisor`. It makes every table as it starts
  (`MishkaAutomation.Memory.Admission`, `MishkaAutomation.Memory.Connections`,
  `MishkaAutomation.Memory.Gate`,
  `MishkaAutomation.Memory.Stats`, `MishkaAutomation.Memory.Triggers`,
  `MishkaAutomation.Memory.Plan`), so the tables live and die with it, and with them the runs they
  count: the supervisor is `rest_for_one`.

  It takes no call; nothing waits for it. It hears:

    * the notices on `"automation:memory"`, and forgets the trigger entries, the opened
      connections or retires the plan they name;
    * a changed setting (`"setting:updated"`, `"setting:destroyed"`) under `automation.`, a
      changed blocklist (`"automation:block_rule:changed"`) and a step type turned off or on
      (`"automation:step_type_switch:changed"`), and drops the gate row of its site, or of every
      site for a setting of every site (`MishkaAutomation.Memory.Gate.drop/1`); a change of a
      site's memory state also tells `[:mishka_cms, :automation_memory, :gate, :changed]`, and
      one of the server cap puts it again (`MishkaAutomation.Memory.NodeCap.refresh/0`), as one of the
      model calls at once does on its queue (`MishkaAutomation.Engine.CallCap.refresh/1`);
    * a cancel another node pressed (`MishkaAutomation.Memory.Control.stop/1`), and a master's
      press for this node (`MishkaAutomation.Memory.Control.on_node/2`);
    * every node's numbers (`MishkaAutomation.Memory.Nodes`), which it keeps in its table;
    * a node that joins, which it tells its numbers at once, and one that leaves, whose borrowed
      places are free again. The nodes the caps are shared among follow
      (`MishkaAutomation.Memory.Cluster`).

  It ticks:

    * each second, the start counts of seconds gone, the level telemetry, each busy site's live
      numbers for the dashboard (`MishkaAutomation.Memory.Level.publish/1`), this node's own
      (`MishkaAutomation.Memory.Nodes.publish/1`), and the samples
      waiting to be written, handed to a task under `MishkaAutomation.Memory.Tasks`;
    * each minute, the counts (`MishkaAutomation.Memory.Stats.flush/0`) and the connections'
      uses (`MishkaAutomation.Memory.Connections.flush/0`), each in a task, the event ids
      heard ten minutes ago, a retired plan (`MishkaAutomation.Memory.Plan.sweep/1`), and the
      places whose caller died before its run was written down
      (`MishkaAutomation.Memory.Admission.reconcile/0`), and those lent to a node that holds them
      no more (`MishkaAutomation.Memory.Admission.settle/1`).

  As it starts it tells `[:mishka_cms, :automation_memory, :gate, :changed]` with `scope: :node`
  and `state: :open`: a test that killed it waits for that.

  With `flush: false` in its config (`config :mishka_automation, MishkaAutomation.Memory.Keeper`)
  it writes no sample and no count, and a caller flushes them itself: the test suite, whose
  database a process of its own may not reach.
  """

  use GenServer

  alias MishkaAutomation.Engine.CallCap

  alias MishkaAutomation.Memory.{
    Admission,
    Cluster,
    Connections,
    Control,
    Gate,
    Level,
    NodeCap,
    Nodes,
    Plan,
    Stats,
    Triggers
  }

  @tasks MishkaAutomation.Memory.Tasks
  @tick 1_000
  @minute 60_000
  @gate [:mishka_cms, :automation_memory, :gate, :changed]
  @heard [
    "setting:updated",
    "setting:destroyed",
    "automation:block_rule:changed",
    "automation:step_type_switch:changed"
  ]

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Process.flag(:message_queue_data, :off_heap)
    :ok = Admission.tables()
    :ok = Connections.tables()
    :ok = Gate.tables()
    :ok = Stats.tables()
    :ok = Triggers.tables()
    :ok = Nodes.tables()
    :ok = Plan.tables()

    for topic <- [Triggers.topic(), Nodes.topic() | @heard],
        do: :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    _ = :net_kernel.monitor_nodes(true)
    :ok = Cluster.refresh()
    for node <- Node.list(), do: Nodes.greet(node, MapSet.new())

    Process.send_after(self(), :tick, @tick)
    Process.send_after(self(), :minute, @minute)
    Process.send_after(self(), :calls, 5 * @tick)
    :telemetry.execute(@gate, %{}, %{scope: :node, id: node(), state: :open, node: node()})
    {:ok, %{flush?: config(:flush), shown: MapSet.new()}}
  end

  @doc false
  @spec config(atom()) :: boolean()
  def config(key),
    do: Keyword.get(Application.get_env(:mishka_automation, __MODULE__, []), key, true)

  @impl true
  def handle_info(:tick, state) do
    Admission.drop_seconds()
    Admission.level()
    shown = Level.publish(state.shown)
    Nodes.publish(shown)
    Cluster.refresh()
    if state.flush? and Stats.samples?(), do: in_task(&Stats.flush_samples/0)
    Process.send_after(self(), :tick, @tick)
    {:noreply, %{state | shown: shown}}
  end

  def handle_info(:minute, state) do
    if state.flush?, do: in_task(&Stats.flush/0)
    if state.flush?, do: in_task(&Connections.flush/0)
    Triggers.sweep()
    Plan.sweep(@minute)
    Admission.reconcile()
    in_task(&Admission.settle/0)
    Process.send_after(self(), :minute, @minute)
    {:noreply, state}
  end

  def handle_info(:calls, state) do
    in_task(&CallCap.refresh/0)
    Process.send_after(self(), :calls, @minute)
    {:noreply, state}
  end

  def handle_info({:automation_memory, :forget, workflow_id, site_id}, state) do
    Triggers.drop(workflow_id, site_id)
    {:noreply, state}
  end

  def handle_info({:automation_memory, :connections, site_id}, state) do
    Connections.drop(site_id)
    {:noreply, state}
  end

  def handle_info({:automation_memory_node, level}, state) do
    Nodes.heard(level)
    if level.node not in Cluster.members(), do: Cluster.refresh()
    {:noreply, state}
  end

  def handle_info({:nodeup, node}, state) do
    Nodes.greet(node, state.shown)
    {:noreply, state}
  end

  def handle_info({:nodedown, node}, state) do
    Nodes.left(node)
    Cluster.refresh()
    Admission.left(node)
    {:noreply, state}
  end

  def handle_info({:automation_memory, :node, action, target}, state) do
    if target == node(), do: Control.node_here(action)
    {:noreply, state}
  end

  def handle_info({:automation_memory, :cancel, scope, from}, state) do
    if from != node(), do: Control.stop(scope)
    {:noreply, state}
  end

  def handle_info({:automation_memory, :retire, workflow_id}, state) do
    Plan.retire(workflow_id)
    {:noreply, state}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "setting:" <> _, payload: %{data: %{key: key} = data}},
        state
      ) do
    if String.starts_with?(key, "automation."), do: Gate.drop(data.site_id || :all)
    if key == Control.state_key(), do: gate_changed(data.site_id)
    if key == NodeCap.key(), do: NodeCap.refresh()
    if key == CallCap.key(), do: in_task(&CallCap.refresh/0)
    {:noreply, state}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:" <> _, payload: %{data: data}},
        state
      ) do
    Gate.drop(Map.get(data, :site_id) || :all)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp gate_changed(site_id) do
    state = if site_id, do: Control.site_state(site_id), else: :on
    :telemetry.execute(@gate, %{}, %{scope: :site, id: site_id, site_id: site_id, state: state})
  end

  defp in_task(fun) do
    {:ok, _pid} = Task.Supervisor.start_child(@tasks, fun, restart: :temporary)
  end
end
