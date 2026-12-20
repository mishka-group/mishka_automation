# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Follow do
  @moduledoc """
  Keeps a linked memory's index in step with its records (`MishkaAutomation.Knowledge.Source`):
  the record is the truth, so every write to it marks its item stale and its `:index` job reads
  it again through the source's read action (fresh, or gone when that read no longer answers it).

  ## The taps

  A site with a memory of a linked system listens on its resource's events through the same taps
  the CMS event trigger has (`MishkaAutomation.Triggers.Taps`): the core's notifier fires
  `"<app>:<resource>:after_save"` after every create and update and
  `"<app>:<resource>:after_<action>"` after each destroy
  (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`), and the site's listened set holds
  `"knowledge:<source key>"` (`key/1`), which `covers/1` those events. A memory made, changed or
  deleted syncs the site's set (`MishkaAutomation.Resources.Notifiers.ListenedEvents`). A heard
  event runs `heard/3` in a task, never in the writer's process: one read of the site's memories
  of that system, one upsert of the item for each (`MishkaAutomation.KnowledgeItem :follow`) and
  one job each.

  ## The sweep

  A resource with no notifier, or an event that was missed (a node down, a write with no
  notifier), is repaired by `sweep/1`, which `MishkaAutomation.KnowledgeItem`'s `:sweep` runs for
  each site with a linked memory every fifteen minutes. For each such memory it reads, through the
  source's read action:

    * **what changed** (`:changed`): the ids and change times of the records whose `updated` is at
      or after the memory's cursor (`swept_at`, when the last sweep began) less five minutes, so a
      write whose transaction ended late or a clock a little behind is still read; then the items
      of those records only. A source of a million records with ten writes since reads ten rows,
      plus the ones of the last five minutes again;
    * **everything** (`:full`): every record's id and change time and every item of the memory, to
      find the records that are gone with no event (deleted with no notifier, no longer answered by
      the read). It runs once the last full read is `full_swept_at`'s `full_sweep_hours` old (24,
      by default, `MishkaAutomation.Knowledge.Source`), the first time, and each time for a source
      with no `updated`.

  Then one bulk upsert of the items that are new, changed since they were indexed, or gone, each
  then queued, and one update of the memory's cursors, which tells nobody (the sweep's own). A
  record whose access changed with no write of its own (a lock it inherits) keeps its old reach
  tags until its next write: the read as the reader at search time still keeps it from anyone it
  does not open for (`MishkaAutomation.Knowledge.Source.allowed/3`).

  ## Telemetry

    * `[:mishka_cms, :automation_knowledge, :item, :stale]` for each item a write or the sweep
      marks (`%{count: 1}`, `site_id`, `memory_id`, `source`);
    * `[:mishka_cms, :automation_knowledge, :swept]` once a memory is swept, with the
      measurements `read` (the records the source's read answered) and `followed`, and the
      metadata `site_id`, `memory_id`, `source` and `sweep` (`:changed` or `:full`, nil for a
      source no plugin answers any more).
  """

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Source, Systems}
  alias MishkaAutomation.{KnowledgeItem, KnowledgeMemory}
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteItem
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  @prefix "knowledge:"
  @swept [:mishka_cms, :automation_knowledge, :swept]
  @overlap_seconds 300

  @doc "The telemetry event of one memory swept."
  @spec swept_event() :: [atom()]
  def swept_event, do: @swept

  @doc "The key a site listens on for a linked source: `\"knowledge:<source key>\"`."
  @spec key(String.t()) :: String.t()
  def key(source_key), do: @prefix <> source_key

  @doc "Whether a listened key is a linked source's (`key/1`), not a trigger's."
  @spec key?(String.t()) :: boolean()
  def key?(key), do: String.starts_with?(key, @prefix)

  @doc """
  The events a linked source's key covers: its resource's `after_save` and the `after_<action>`
  of each of its destroy actions; none for a source no plugin answers.
  """
  @spec covers(String.t()) :: [String.t()]
  def covers(@prefix <> source_key) do
    case Source.fetch(source_key) do
      {:ok, %{source: %{resource: resource}}} -> events(resource)
      :error -> []
    end
  end

  def covers(_key), do: []

  defp events(resource) do
    destroys =
      for %{type: :destroy, name: name} <- Ash.Resource.Info.actions(resource),
          do: PluginHook.event_name(resource, name)

    [PluginHook.save_event_name(resource) | destroys]
  end

  @doc "Whether `event` is one a linked source's key covers (`covers/1`)."
  @spec event?(String.t()) :: boolean()
  def event?(event),
    do: Enum.any?(Source.linked(), &(event in events(&1.source.resource)))

  @doc """
  The keys `site_id` listens on for its linked memories, as `MishkaAutomation.Triggers.Taps`
  keeps a site's set. One query.
  """
  @spec listened(String.t()) :: %{String.t() => :background}
  def listened(site_id) do
    site_id
    |> linked_memories()
    |> Map.new(&{key(&1.system), :background})
  end

  @doc "Every site's keys (`listened/1`), by site. One query."
  @spec listened_all() :: %{String.t() => %{String.t() => :background}}
  def listened_all do
    nil
    |> linked_memories()
    |> Enum.group_by(& &1.site_id, &{key(&1.system), :background})
    |> Map.new(fn {site_id, keys} -> {site_id, Map.new(keys)} end)
  end

  defp linked_memories(site_id) do
    KnowledgeMemory
    |> Ash.Query.for_read(:linked, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.select([:id, :site_id, :system, :swept_at, :full_swept_at])
    |> Ash.read!()
    |> Enum.filter(&Systems.linked?(&1.system))
  end

  @doc """
  What a tap runs for a linked source's `keys` when one of their events fired with `record` on
  `site_id`: marks the record's item stale in each memory of those systems and queues it.
  """
  @spec heard([String.t()], term(), String.t()) :: non_neg_integer()
  def heard(keys, %{id: record_id}, site_id) when is_binary(record_id) do
    systems = Enum.map(keys, fn @prefix <> source_key -> source_key end)

    KnowledgeMemory
    |> Ash.Query.filter(system in ^systems)
    |> Ash.Query.select([:id, :system])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(&%{memory_id: &1.id, source: &1.system, record_id: record_id})
    |> followed(site_id)
  end

  def heard(_keys, _record, _site_id), do: 0

  @doc """
  Sweeps every linked memory of `site_id` (see "The sweep"), answering how many items it marked.
  """
  @spec sweep(String.t()) :: non_neg_integer()
  def sweep(site_id) do
    site_id
    |> linked_memories()
    |> Enum.sum_by(&swept(&1, site_id))
  end

  defp swept(memory, site_id) do
    {sweep, read, followed} =
      case Source.fetch(memory.system) do
        {:ok, source} -> memory |> kind(source, DateTime.utc_now()) |> run(memory, source)
        :error -> {nil, 0, 0}
      end

    :telemetry.execute(@swept, %{read: read, followed: followed}, %{
      site_id: site_id,
      memory_id: memory.id,
      source: memory.system,
      sweep: sweep
    })

    followed
  end

  defp run({sweep, since, started}, memory, source) do
    {read, rows} = changed(memory, source, since)
    followed = followed(rows, memory.site_id)
    stamp(memory, sweep, started)
    {sweep, read, followed}
  end

  defp kind(%{swept_at: %DateTime{} = swept_at} = memory, %{source: source}, started)
       when not is_nil(source.updated) do
    case full_due?(memory.full_swept_at, source.full_sweep_hours, started) do
      true -> {:full, nil, started}
      false -> {:changed, DateTime.add(swept_at, -@overlap_seconds, :second), started}
    end
  end

  defp kind(_memory, _source, started), do: {:full, nil, started}

  defp full_due?(nil, _hours, _started), do: true

  defp full_due?(full_swept_at, hours, started),
    do: DateTime.diff(started, full_swept_at, :second) >= hours * 3600

  defp changed(memory, %{source: %{updated: updated}} = source, since) do
    records =
      source
      |> Source.stream(memory.site_id, List.wrap(updated), since)
      |> Map.new(&{&1.id, updated && Map.get(&1, updated)})

    items = items(memory, since, Map.keys(records))

    new_or_changed =
      for {id, changed_at} <- records, after?(changed_at, items[id]), do: id

    gone =
      for {id, item} <- items,
          is_nil(since),
          item.state != :gone,
          not is_map_key(records, id),
          do: id

    rows =
      Enum.map(
        new_or_changed ++ gone,
        &%{memory_id: memory.id, source: memory.system, record_id: &1}
      )

    {map_size(records), rows}
  end

  defp items(_memory, %DateTime{}, []), do: %{}

  defp items(memory, since, record_ids) do
    KnowledgeItem
    |> Ash.Query.filter(memory_id == ^memory.id and not is_nil(record_id))
    |> of_records(since, record_ids)
    |> Ash.Query.select([:record_id, :state, :indexed_at, :stale_at, :failed_at, :skipped_at])
    |> Ash.read!(tenant: memory.site_id, authorize?: false)
    |> Map.new(&{&1.record_id, &1})
  end

  defp of_records(query, nil, _record_ids), do: query

  defp of_records(query, _since, record_ids),
    do: Ash.Query.filter(query, record_id in ^record_ids)

  defp stamp(memory, sweep, started) do
    stamps =
      case sweep do
        :full -> %{swept_at: started, full_swept_at: started}
        :changed -> %{swept_at: started}
      end

    %Ash.BulkResult{status: :success} =
      KnowledgeMemory
      |> Ash.Query.do_filter(id: memory.id)
      |> Ash.bulk_update(:swept, stamps,
        tenant: memory.site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true
      )
  end

  defp after?(_changed_at, nil), do: true
  defp after?(_changed_at, %{state: :stale}), do: false
  defp after?(nil, _item), do: false

  defp after?(changed_at, item) do
    seen = item.indexed_at || item.failed_at || item.skipped_at || item.stale_at
    is_nil(seen) or DateTime.compare(to_datetime(changed_at), seen) == :gt
  end

  defp to_datetime(%DateTime{} = at), do: at
  defp to_datetime(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")

  defp followed([], _site_id), do: 0

  defp followed(rows, site_id) do
    %Ash.BulkResult{status: :success, records: items} =
      Ash.bulk_create(rows, KnowledgeItem, :follow,
        tenant: site_id,
        authorize?: false,
        upsert?: true,
        upsert_identity: :one_record,
        return_records?: true,
        return_errors?: true,
        batch_size: 500
      )

    AshOban.run_triggers(items, :index, tenant: site_id)

    for item <- items,
        do:
          :telemetry.execute(KnowledgeNoteItem.stale_event(), %{count: 1}, %{
            site_id: site_id,
            memory_id: item.memory_id,
            source: item.source
          })

    length(items)
  end
end
