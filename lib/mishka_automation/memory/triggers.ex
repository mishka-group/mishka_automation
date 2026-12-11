# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Triggers do
  @moduledoc """
  What a trigger's call needs of its trigger and its workflow, kept in memory (#142, ADR 0015),
  so a webhook of a memory workflow reads no row: the trigger (its settings, switch, sealed
  secret) and its workflow's `state`, `level`, `live_mode` and `live_version_id`.

  `entry/2` answers the kept entry of a trigger, or reads it once (one query, the trigger with its
  workflow) and keeps it for 30 seconds. A change of a trigger or of a workflow (a publish, a
  pause, a removal) is told to every node on `MishkaCmsCore.PubSub`'s `"automation:memory"`
  (`MishkaAutomation.Resources.Notifiers.MemoryNotices`), and each forgets that workflow's
  entries at once; the 30 seconds are the net for a notice that never came.

  It also keeps the event ids a memory workflow's triggers heard (`first?/3`), so the same call
  sent again within ten minutes starts nothing while its trigger keeps `dedupe`: per node, and
  not kept over a restart, where a durable workflow's ids are kept as rows for the site's
  `dedupe_hours`.

  Its process owns the two tables, and the one of kept plans (`MishkaAutomation.Memory.Plan.put/1`)
  whose retired ones it has erased each minute (`MishkaAutomation.Memory.Plan.sweep/1`), and
  listens for the notices; it is on no caller's way: a
  lookup reads the table itself. As it starts it has every live memory version's plan built
  (`MishkaAutomation.Memory.Plan.warm/0`, in a task), unless its config says `warm: false` (the
  test suite, whose database a process of its own may not reach).
  """

  use GenServer

  require Ash.Query

  alias MishkaAutomation.Memory.Plan

  @table __MODULE__
  @seen MishkaAutomation.Memory.Triggers.Seen
  @topic "automation:memory"
  @pubsub MishkaCmsCore.PubSub
  @ttl_ms 30_000
  @seen_ms 600_000
  @sweep 60_000
  @engine %{private: %{ash_oban?: true}}

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@seen, [:named_table, :public, :set, write_concurrency: true])
    :ets.new(Plan.kept_table(), [:named_table, :public, :set])
    :ok = Phoenix.PubSub.subscribe(@pubsub, @topic)
    Process.send_after(self(), :sweep, @sweep)
    {:ok, %{}, {:continue, :warm}}
  end

  @impl true
  def handle_continue(:warm, state) do
    if Keyword.get(Application.get_env(:mishka_automation, __MODULE__, []), :warm, true),
      do: Task.start(&Plan.warm/0)

    {:noreply, state}
  end

  @doc "The PubSub topic the notices of a changed trigger or workflow go on."
  @spec topic() :: String.t()
  def topic, do: @topic

  @doc """
  The entry of the trigger `id` of `site_id`: `{:ok, %{trigger: trigger, workflow: workflow}}`,
  or `:error` when there is no such trigger on the site.
  """
  @spec entry(String.t(), String.t()) :: {:ok, map()} | :error
  def entry(id, site_id) do
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(@table, id) do
      [{^id, ^site_id, _workflow_id, entry, until}] when until > now -> {:ok, entry}
      _none -> read(id, site_id, now)
    end
  end

  defp read(id, site_id, now) do
    MishkaAutomation.Trigger
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(workflow: [:state, :level, :live_mode, :live_version_id])
    |> Ash.read_one(tenant: site_id, context: @engine, authorize?: false)
    |> kept(site_id, now)
  end

  defp kept({:ok, %{workflow: %{} = workflow} = trigger}, site_id, now) do
    entry = %{trigger: %{trigger | workflow: nil}, workflow: Map.take(workflow, fields())}
    :ets.insert(@table, {trigger.id, site_id, workflow.id, entry, now + @ttl_ms})
    {:ok, entry}
  end

  defp kept(_none, _site_id, _now), do: :error

  defp fields, do: [:id, :site_id, :state, :level, :live_mode, :live_version_id]

  @doc """
  Forgets the entries of `workflow_id`'s triggers on this node at once, and tells every other node
  to (the change's own process calls it, so its next call reads the change).
  """
  @spec forget(String.t()) :: :ok
  def forget(workflow_id) do
    dropped(workflow_id)
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_memory, :forget, workflow_id})
  end

  defp dropped(workflow_id), do: :ets.match_delete(@table, {:_, :_, workflow_id, :_, :_})

  @doc """
  Whether `event_id` is the first this node heard for the trigger `trigger_id` within ten
  minutes: `true`, and it is kept, or `false` for a repeat. Atomic: of two calls at once only one
  is first.
  """
  @spec first?(String.t(), String.t()) :: boolean()
  def first?(trigger_id, event_id),
    do: :ets.insert_new(@seen, {{trigger_id, event_id}, System.monotonic_time(:millisecond)})

  @impl true
  def handle_info({:automation_memory, :forget, workflow_id}, state) do
    dropped(workflow_id)
    {:noreply, state}
  end

  def handle_info(:sweep, state) do
    old = System.monotonic_time(:millisecond) - @seen_ms
    :ets.select_delete(@seen, [{{:_, :"$1"}, [{:<, :"$1", old}], [true]}])
    _erased = Plan.sweep(@sweep)
    Process.send_after(self(), :sweep, @sweep)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}
end
