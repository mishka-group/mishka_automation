# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Control do
  @moduledoc """
  The controls of memory runs (#142, ADR 0017), as two kinds:

    * **a saved state**, one a scope: a site's (`state_key/0`, a setting) and a workflow's
      (`MishkaAutomation.Workflow`'s `memory_state`), each `on`, `paused` or `durable`. The
      strictest wins (`state/2`): a paused scope refuses new starts (`:paused`, a webhook's
      `503`), a durable one runs them as durable runs (`:durable`, which the trigger spills).
      Runs in flight finish. Each node reads the saved value: the site's through its gate row
      (`MishkaAutomation.Memory.Gate`), the workflow's through the trigger cache
      (`MishkaAutomation.Memory.Triggers`), each dropped on the change's notice.
    * **a command**, which acts once: `cancel/1` stops the runs in flight of a site or a
      workflow, on this node at once and on every other through `"automation:memory"`, heard by
      each other node's `MishkaAutomation.Memory.Keeper` (`stop/1`; this node's skips it). Each run's
      watcher asks it to stop (`MishkaAutomation.Memory.Watcher.cancel/2`), and counts it as
      `:cancelled` however its end reaches the watcher.

  Nothing here names a process on another node. The presses are kept as
  `MishkaAutomation.MemoryAction` rows.

  ## Telemetry

    * `[:mishka_cms, :automation_memory, :gate, :changed]` when a node applied a change of a
      site's state (`:site_id`, `:state`), from the Keeper.
    * `[:mishka_cms, :automation_memory, :run, :cancelled]`, `%{count: n}`, the runs a node asked
      to stop, with `:scope` (`:node` for a node's cancel).
    * `[:mishka_cms, :automation_memory, :gate, :changed]` with `scope: :node` and `state:
      :closed` or `:open` when a node stopped or took memory runs again (`on_node/2`).
  """

  alias MishkaAutomation.Memory.{Admission, Nodes, Watcher}

  @state "automation.memory.state"
  @states ~w(on paused durable)
  @topic "automation:memory"
  @pubsub MishkaCmsCore.PubSub
  @cancelled [:mishka_cms, :automation_memory, :run, :cancelled]
  @gate [:mishka_cms, :automation_memory, :gate, :changed]

  @typedoc "A memory state."
  @type state :: :on | :paused | :durable

  @typedoc "What a cancel stops: a site's runs, or one workflow's."
  @type scope :: {:site, String.t()} | {:workflow, String.t()}

  @doc "The setting a site's memory state is kept under."
  @spec state_key() :: String.t()
  def state_key, do: @state

  @doc "A site's memory state, read from the settings cache: `:on` when it holds none."
  @spec site_state(String.t()) :: state()
  def site_state(site_id) do
    case MishkaCmsCore.Settings.get(@state, nil, site_id) do
      value when value in @states -> String.to_existing_atom(value)
      _none -> :on
    end
  end

  @doc """
  The state that holds of a site's `site` state and a workflow's `workflow` state: the strictest
  (`:paused` over `:durable` over `:on`).
  """
  @spec state(state(), state() | nil) :: state()
  def state(:paused, _workflow), do: :paused
  def state(_site, :paused), do: :paused
  def state(:durable, _workflow), do: :durable
  def state(_site, :durable), do: :durable
  def state(_site, _workflow), do: :on

  @doc """
  Stops the runs in flight of `scope` on every node: on this one at once, on the others when
  they hear it. Answers how many this node stopped.
  """
  @spec cancel(scope()) :: non_neg_integer()
  def cancel(scope) do
    count = stop(scope)
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_memory, :cancel, scope, node()})
    count
  end

  @doc """
  A master's press for the node `target` (the Control room's Nodes tab): `:close` stops it taking
  memory runs (those in flight finish; not saved, so a restarted node takes them again), `:open`
  takes them again, `:cancel` stops every run in flight on it. On this node at once, on another
  when its Keeper hears it. Answers how many runs a cancel stopped here, else nil.
  """
  @spec on_node(:close | :open | :cancel, node()) :: non_neg_integer() | nil
  def on_node(action, target) when action in [:close, :open, :cancel] do
    case target == node() do
      true ->
        node_here(action)

      false ->
        Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_memory, :node, action, target})
        nil
    end
  end

  @doc false
  @spec node_here(:close | :open | :cancel) :: non_neg_integer() | nil
  def node_here(:cancel), do: stop(:node)

  def node_here(action) do
    :ok = if action == :close, do: Admission.close(), else: Admission.open()
    Nodes.closed(action == :close)
    state = if action == :close, do: :closed, else: :open
    :telemetry.execute(@gate, %{}, %{scope: :node, id: node(), state: state, node: node()})
    nil
  end

  @doc "Asks the watchers of this node's runs in flight of `scope` to stop them; answers how many."
  @spec stop(scope() | :node) :: non_neg_integer()
  def stop(scope) do
    tasks = Admission.tasks(scope)
    Enum.each(tasks, fn {pid, partition} -> Watcher.cancel(Watcher.of(partition), pid) end)
    :telemetry.execute(@cancelled, %{count: length(tasks)}, %{scope: scope})
    length(tasks)
  end
end
