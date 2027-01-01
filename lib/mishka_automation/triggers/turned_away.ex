# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.TurnedAway do
  @moduledoc """
  What a flood costs this node (#343): two ETS writes a call, never a query a call.

  Once a workflow has as many starts waiting as it may
  (`MishkaAutomation.Triggers.Waiting`), its next event or call is turned away. The decision is the
  fire's, made under the site's start lock, so every server agrees on it
  (`MishkaAutomation.Resources.Actions.Fire`). Then this node remembers that the workflow is full
  (`full/1`), and the two doors a flood comes through, a webhook call and the CMS events heard, ask
  `full?/1` first: while it is, the call is counted (`count/2`) and goes no further.

  The memory never decides alone for long. After a second one caller is let through to ask the
  database again, the others still turned away; and a start that began, or one the release let
  begin on any node, has every node forget it at once (`room/1`), so no call is turned away while
  there is room.

  The counts are written every five seconds (`flush/0` writes them at once), one row for a trigger
  and a minute (`MishkaAutomation.StartCount`) and one upsert for a site, and as the node stops. A
  counter taken is gone from the table, so nothing is counted twice; counts the database could not
  take go back into it and are written with the next ones.

  The table is made for many writers: a call reads its flag and adds to a counter in turn, so it has
  no `read_concurrency`. With `write_concurrency: :auto` asking its size or memory is slow: never do
  that for a call.

  `logs?/1` bounds the other rows a flood could write: a call that starts nothing (not signed,
  repeated, skipped) is kept as a signal at most 60 times a minute for a trigger on a node; the
  rest are counted (`unlogged`). An event the trigger's "Only when" does not hold for is only counted
  (`unmatched`), so its card can say that the event came.

  ## Telemetry

    * `[:mishka_cms, :automation_trigger, :turned_away]` (`turned_away_event/0`) for each trigger
      and batch written, with the measurement `:count` and the metadata `:site_id`, `:workflow_id`,
      `:trigger_id` and `:minute`.

  ## Options

  `config :mishka_automation, #{inspect(__MODULE__)}, every: 5_000` (milliseconds between two
  batches), `again: 1_000` (how long a full workflow is remembered) and `logged: 60`.
  """

  use GenServer

  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.StartCount
  alias MishkaAutomation.Triggers.{Gather, Waiting}

  @table __MODULE__
  @room "automation:starts:room"
  @engine %{private: %{ash_oban?: true}}
  @turned_away [:mishka_cms, :automation_trigger, :turned_away]
  @batch 500

  @doc "The telemetry event of a batch of events and calls turned away, see the moduledoc."
  @spec turned_away_event() :: [atom()]
  def turned_away_event, do: @turned_away

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Counts one event or call of `trigger` (its `id`, `workflow_id` and `site_id`) in the minute that
  goes on, as `:turned_away`, `:unlogged` or `:unmatched`.
  """
  @spec count(map(), :turned_away | :unlogged | :unmatched) :: :ok
  def count(trigger, what) do
    key = {:count, trigger.site_id, trigger.workflow_id, trigger.id, minute(), what}
    :ets.update_counter(@table, key, 1, {key, 0})
    :ok
  end

  @doc "This node remembers that the workflow has as many starts waiting as it may."
  @spec full(String.t()) :: :ok
  def full(workflow_id) do
    :ets.insert(@table, {{:full, workflow_id}, now() + option(:again, 1_000)})
    :ok
  end

  @doc """
  Whether this node remembers the workflow as full. A second after it was last sure, one caller
  hears false and so asks the database, and the others still hear true.
  """
  @spec full?(String.t()) :: boolean()
  def full?(workflow_id) do
    key = {:full, workflow_id}

    case :ets.lookup(@table, key) do
      [] -> false
      [{^key, until}] -> until > now() or not asks?(key, until)
    end
  end

  defp asks?(key, until) do
    later = {key, now() + option(:again, 1_000)}
    :ets.select_replace(@table, [{{key, until}, [], [{:const, later}]}]) == 1
  end

  @doc "A start of the workflow began or may wait again: this node forgets that it was full."
  @spec room(String.t()) :: :ok
  def room(workflow_id) do
    :ets.delete(@table, {:full, workflow_id})
    :ok
  end

  @doc "Every node forgets that the workflow was full, as starts of it began."
  @spec room_everywhere(String.t()) :: :ok
  def room_everywhere(workflow_id) do
    room(workflow_id)
    Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, @room, {:room, workflow_id})
  end

  @doc """
  Whether one more call of `trigger` that starts nothing is kept as a signal in `minute`, by the
  clock, the one that goes on when none is given; else it is counted (`unlogged`).
  """
  @spec logs?(map(), DateTime.t()) :: boolean()
  def logs?(trigger, minute \\ minute()) do
    key = {:logged, trigger.id, minute}

    case :ets.update_counter(@table, key, 1, {key, 0}) <= option(:logged, 60) do
      true ->
        true

      false ->
        count(trigger, :unlogged)
        false
    end
  end

  @doc """
  Writes this node's counts now, in the caller: for each site one upsert for #{@batch} triggers and
  minutes, and one read of the workflows that turned something away.
  """
  @spec flush() :: :ok
  def flush do
    @table
    |> :ets.select([{{{:count, :_, :_, :_, :_, :_}, :_}, [], [{:element, 1, :"$_"}]}])
    |> Enum.flat_map(&:ets.take(@table, &1))
    |> Enum.group_by(fn {{:count, site_id, _workflow, _trigger, _minute, _what}, _count} ->
      site_id
    end)
    |> Enum.each(&write/1)

    forget_old()
  end

  # In the order of their triggers, so two servers that write the same rows never wait for each other.
  defp write({site_id, counted}) do
    counted
    |> Enum.group_by(fn {{:count, _site, workflow_id, trigger_id, minute, _what}, _count} ->
      %{workflow_id: workflow_id, trigger_id: trigger_id, minute: minute}
    end)
    |> Enum.sort_by(fn {named, _rows} -> {named.trigger_id, DateTime.to_unix(named.minute)} end)
    |> Enum.chunk_every(@batch)
    |> Enum.flat_map(&written(&1, site_id))
    |> Enum.flat_map(&told(&1, site_id))
    |> Enum.uniq()
    |> Waiting.turning_away(site_id)
  end

  # Those of the `minutes` that now stand in the database: one statement writes them all or none.
  defp written(minutes, site_id) do
    minutes
    |> Enum.map(fn {named, rows} -> rows |> counts() |> Map.merge(named) end)
    |> Ash.bulk_create(StartCount, :add,
      tenant: site_id,
      context: @engine,
      batch_size: @batch,
      notify?: true,
      return_errors?: true
    )
    |> case do
      %{status: :success} -> minutes
      %{errors: errors} -> refused(minutes, Ash.Error.to_error_class(errors), site_id)
    end
  end

  # A trigger, a workflow or a site deleted since it was counted is forgotten, alone: a batch that
  # holds one is written in halves.
  defp refused([_deleted], %Ash.Error.Invalid{}, _site_id), do: []

  defp refused(minutes, %Ash.Error.Invalid{}, site_id) do
    minutes
    |> Enum.split(minutes |> Enum.count() |> div(2))
    |> Tuple.to_list()
    |> Enum.flat_map(&written(&1, site_id))
  end

  # Nothing of them was written: they go back beside what was counted meanwhile.
  defp refused(minutes, error, site_id) do
    for {_named, rows} <- minutes, {key, count} <- rows do
      :ets.update_counter(@table, key, count, {key, 0})
    end

    Logger.warning(
      "Automation could not write the calls counted for #{Enum.count(minutes)} triggers and " <>
        "minutes of the site #{site_id}, and tries again: " <> Raised.kinds(error)
    )

    []
  end

  defp counts(rows), do: Map.new(rows, fn {key, count} -> {elem(key, 5), count} end)

  defp told({named, rows}, site_id) do
    case counts(rows) do
      %{turned_away: count} ->
        :telemetry.execute(@turned_away, %{count: count}, Map.put(named, :site_id, site_id))
        [named.workflow_id]

      _only_unlogged_or_unmatched ->
        []
    end
  end

  defp forget_old do
    this = minute()

    :ets.select_delete(@table, [
      {{{:logged, :_, :"$1"}, :_}, [{:"=/=", :"$1", {:const, this}}], [true]}
    ])

    :ok
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: :auto])

    :ok = Gather.table()
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, @room)
    {:ok, schedule(%{})}
  end

  @impl true
  def handle_info(:flush, state) do
    flush()
    {:noreply, schedule(state)}
  end

  def handle_info({:room, workflow_id}, state) do
    room(workflow_id)
    {:noreply, state}
  end

  defp schedule(state) do
    Process.send_after(self(), :flush, option(:every, 5_000))
    state
  end

  defp option(name, default),
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(name, default)

  defp now, do: System.monotonic_time(:millisecond)

  defp minute, do: %{DateTime.utc_now(:second) | second: 0}
end
