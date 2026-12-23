# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Triggers do
  @moduledoc """
  What a trigger's call needs of its trigger and its workflow, kept in memory (#142, ADR 0017),
  so a webhook of a memory workflow reads no row: the trigger (its settings, switch, sealed
  secret) and its workflow's `state`, `level`, `live_mode`, `live_version_id`,
  `memory_at_once`, `memory_state`, whether it skips its runs while a connection is refused
  (`skipping_connection_id`, `skipping_name`, `skipping_count`, ADR 0020), and why its own person
  may not start it (`start_refusal`, nil when they may): read from their permissions only when the
  workflow asks for one more (`MishkaAutomation.Workflow.StarterPermission`), so one taken from
  them holds within the 30 seconds an entry is kept.

  `entry/2` answers the kept entry of a trigger, or reads it once (one query, the trigger with its
  workflow) and keeps it for 30 seconds; then the one caller that wins the entry's time
  (`:ets.select_replace/2`) reads it again while the others go on with the one they read. A change of a trigger or of a workflow (a publish, a
  pause, a removal) is told to every node on `MishkaCmsCore.PubSub`'s `"automation:memory"`
  (`MishkaAutomation.Resources.Notifiers.MemoryNotices`), and each forgets that workflow's
  entries at once; the 30 seconds are the net for a notice that never came.

  It keeps, too, the triggers of a site that listen on each CMS event (`listening/3`), so a warm
  node starts an event's runs with no read.

  It also keeps the event ids a memory workflow's triggers heard (`first?/3`), so the same call
  sent again within ten minutes starts nothing while its trigger keeps `dedupe`: per node, and
  not kept over a restart, where a durable workflow's ids are kept as rows for the site's
  `dedupe_hours`.

  Its tables are made and owned by `MishkaAutomation.Memory.Keeper` (`tables/0`), which hears
  the notices and calls `drop/1`, and each minute `sweep/0`; a lookup reads the table itself, so
  no process is on a caller's way.
  """

  require Ash.Query

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Workflow.StarterPermission

  @table __MODULE__
  @listening MishkaAutomation.Memory.Triggers.Listening
  @seen MishkaAutomation.Memory.Triggers.Seen
  @topic "automation:memory"
  @pubsub MishkaCmsCore.PubSub
  @ttl_ms 30_000
  @seen_ms 600_000
  @engine %{private: %{ash_oban?: true}}

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@listening, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@seen, [:named_table, :public, :set, write_concurrency: true])
    :ok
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
      [{^id, ^site_id, _workflow_id, entry, until}] when until > now ->
        {:ok, entry}

      [{^id, ^site_id, workflow_id, entry, until}] ->
        renewed(id, site_id, workflow_id, entry, until, now)

      _none ->
        read(id, site_id, now)
    end
  end

  # The one that moves the entry's time on reads it again; the others keep the entry they read.
  defp renewed(id, site_id, workflow_id, entry, until, now) do
    taken =
      :ets.select_replace(@table, [
        {{id, site_id, workflow_id, :"$1", until}, [],
         [{{id, site_id, workflow_id, :"$1", now + @ttl_ms}}]}
      ])

    case taken do
      1 -> id |> read(site_id, now) |> gone(id)
      0 -> {:ok, entry}
    end
  end

  defp read(id, site_id, now) do
    MishkaAutomation.Trigger
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(
      workflow: [
        :state,
        :level,
        :live_mode,
        :live_version_id,
        :memory_at_once,
        :memory_state,
        :skipping_connection_id,
        :skipping_name,
        :skipping_count,
        :starter_permission,
        :owner_id,
        :created_by_id,
        :live_needs
      ]
    )
    |> Ash.read_one(tenant: site_id, context: @engine, authorize?: false)
    |> kept(site_id, now)
  end

  defp kept({:ok, %{workflow: %{} = workflow} = trigger}, site_id, now) do
    entry = %{
      trigger: %{trigger | workflow: nil},
      workflow:
        workflow
        |> Map.take(fields())
        |> Map.merge(%{start_refusal: start_refusal(workflow), needs: Needs.starts_of(workflow)})
    }

    :ets.insert(@table, {trigger.id, site_id, workflow.id, entry, now + @ttl_ms})
    {:ok, entry}
  end

  defp kept(_none, _site_id, _now), do: :error

  defp start_refusal(%{starter_permission: nil}), do: nil

  defp start_refusal(workflow) do
    case Fire.runs_as(workflow) do
      {:ok, person} -> StarterPermission.refusal(workflow, person, :runs_as)
      {:failed, sentence} -> sentence
    end
  end

  defp gone(:error, id) do
    :ets.delete(@table, id)
    :error
  end

  defp gone(found, _id), do: found

  defp fields,
    do: [
      :id,
      :site_id,
      :state,
      :level,
      :live_mode,
      :live_version_id,
      :memory_at_once,
      :memory_state,
      :skipping_connection_id,
      :skipping_name,
      :skipping_count
    ]

  @doc """
  The triggers of `site_id` that listen on the CMS event `key`: kept, or read with `read` (the
  Trigger's `:listening` read, a function of no argument) and kept for 30 seconds, renewed by one
  caller as `entry/2` is. So a warm node starts the runs of an event with no read: each
  trigger's own entry (`entry/2`) says whether its workflow runs in memory. A change of a trigger
  or a workflow of the site forgets the site's lists on every node (`forget/2`).
  """
  @spec listening(String.t(), String.t(), (-> [struct()])) :: [struct()]
  def listening(site_id, key, read) do
    now = System.monotonic_time(:millisecond)
    id = {site_id, key}

    case :ets.lookup(@listening, id) do
      [{^id, triggers, until}] when until > now ->
        triggers

      [{^id, triggers, until}] ->
        taken =
          :ets.select_replace(@listening, [
            {{id, :"$1", until}, [], [{{{id}, :"$1", now + @ttl_ms}}]}
          ])

        if taken == 1, do: listened(id, read, now), else: triggers

      [] ->
        listened(id, read, now)
    end
  end

  defp listened(id, read, now) do
    triggers = read.()
    :ets.insert(@listening, {id, triggers, now + @ttl_ms})
    triggers
  end

  @doc """
  Forgets the entries of `workflow_id`'s triggers and the lists of `site_id`'s listening triggers
  on this node at once, and tells every other node to (the change's own process calls it, so its
  next call reads the change).
  """
  @spec forget(String.t(), String.t() | nil) :: :ok
  def forget(workflow_id, site_id) do
    drop(workflow_id, site_id)
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_memory, :forget, workflow_id, site_id})
  end

  @doc """
  Tells every node to retire the memory plan of `workflow_id`
  (`MishkaAutomation.Memory.Plan.retire/1`), and retires it on this one.
  """
  @spec retire(String.t()) :: :ok | {:error, term()}
  def retire(workflow_id) do
    MishkaAutomation.Memory.Plan.retire(workflow_id)
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_memory, :retire, workflow_id})
  end

  @doc "Forgets the entries of `workflow_id`'s triggers and `site_id`'s listening lists on this node."
  @spec drop(String.t(), String.t() | nil) :: true
  def drop(workflow_id, site_id) do
    :ets.match_delete(@table, {:_, :_, workflow_id, :_, :_})
    :ets.match_delete(@listening, {{site_id, :_}, :_, :_})
  end

  @doc """
  Whether `event_id` is the first this node heard for the trigger `trigger_id` within ten
  minutes: `true`, and it is kept, or `false` for a repeat. Atomic: of two calls at once only one
  is first.
  """
  @spec first?(String.t(), String.t()) :: boolean()
  def first?(trigger_id, event_id),
    do: :ets.insert_new(@seen, {{trigger_id, event_id}, System.monotonic_time(:millisecond)})

  @doc """
  Forgets that the trigger heard the event id of `seen` (`{trigger_id, event_id}`, from
  `first?/2`), so the same call sent again starts a run: its start was refused, or its run did
  not end `:ok`. `nil` (no dedupe) does nothing.
  """
  @spec unsee({String.t(), String.t()} | nil) :: true
  def unsee(nil), do: true
  def unsee(seen), do: :ets.delete(@seen, seen)

  @doc "Forgets the event ids heard more than ten minutes ago. The Keeper calls it each minute."
  @spec sweep() :: non_neg_integer()
  def sweep do
    old = System.monotonic_time(:millisecond) - @seen_ms
    :ets.select_delete(@seen, [{{:_, :"$1"}, [{:<, :"$1", old}], [true]}])
  end
end
