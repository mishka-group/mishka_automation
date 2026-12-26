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

  The counts are written every five seconds (`flush/0` writes them at once), one upsert for a
  trigger and a minute (`MishkaAutomation.StartCount`), and as the node stops. A counter taken is
  gone from the table, so nothing is counted twice.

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

  @doc "Writes this node's counts now, in the caller."
  @spec flush() :: :ok
  def flush do
    @table
    |> :ets.select([{{{:count, :_, :_, :_, :_, :_}, :_}, [], [{:element, 1, :"$_"}]}])
    |> Enum.flat_map(&:ets.take(@table, &1))
    |> Enum.group_by(fn {{:count, site, workflow, trigger, minute, _what}, _count} ->
      {site, workflow, trigger, minute}
    end)
    |> Enum.each(&write/1)

    forget_old()
  end

  defp write({{site_id, workflow_id, trigger_id, minute}, rows}) do
    counts = Map.new(rows, fn {key, count} -> {elem(key, 5), count} end)
    named = %{workflow_id: workflow_id, trigger_id: trigger_id, minute: minute}

    StartCount
    |> Ash.Changeset.for_create(:add, Map.merge(counts, named), tenant: site_id, context: @engine)
    |> Ash.create()
    |> case do
      {:ok, _row} ->
        told(counts[:turned_away] || 0, Map.put(named, :site_id, site_id))

      # Its trigger, its workflow or its site was deleted since it was counted.
      {:error, %Ash.Error.Invalid{}} ->
        :ok

      {:error, error} ->
        Logger.warning(
          "Automation could not write the calls counted for the trigger #{trigger_id} (#{inspect(counts)}): " <>
            Raised.kinds(error)
        )
    end
  end

  defp told(0, _named), do: :ok

  defp told(count, named) do
    :telemetry.execute(@turned_away, %{count: count}, named)
    Waiting.turning_away(named.workflow_id, named.site_id)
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
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      read_concurrency: true
    ])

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
