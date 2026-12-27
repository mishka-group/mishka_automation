# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.DeepStops do
  @moduledoc """
  How often a CMS event tap refused a hop of a chain of workflows for its depth (#147), kept on
  the triggers that listen on it, so a workflow's Triggers tab says "Stopped 3 times today: the
  chain was deeper than the site allows".

  The tap refuses such a hop before any trigger is read, with no query
  (`MishkaAutomation.Triggers.Taps`), and it stays so: `count/2` only bumps an ETS counter per
  site and event, with the last time. This server takes the counters every minute (`flush/0`
  takes them at once) and writes them in one batch: one read of the site's event triggers that
  listen on a counted event, then each one's `MishkaAutomation.Trigger :deep_stopped`, which adds
  the count to the day's (`deep_stops` on `deep_stopped_on`, a day of its site) or starts the day over.
  A counter taken is gone from the table, so two nodes, or a counter bumped while a batch is
  written, are never counted twice.

  ## Options

  `config :mishka_automation, #{inspect(__MODULE__)}, every: 60_000` (milliseconds between two
  batches).
  """

  use GenServer

  require Ash.Query

  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Trigger

  @table __MODULE__
  @engine %{private: %{ash_oban?: true}}

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Counts one hop of `event` on `site_id` refused for its depth: two ETS writes, no query, no
  message to this server.
  """
  @spec count(String.t(), String.t()) :: :ok
  def count(site_id, event) do
    key = {site_id, event}
    now = DateTime.utc_now()
    :ets.update_counter(@table, key, {2, 1}, {key, 0, now})
    :ets.update_element(@table, key, {3, now})
    :ok
  end

  @doc "Writes the counters now, and answers once they are written."
  @spec flush() :: :ok
  def flush, do: GenServer.call(__MODULE__, :flush)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, write_concurrency: true])
    {:ok, schedule(%{})}
  end

  @impl true
  def handle_call(:flush, _from, state) do
    write()
    {:reply, :ok, state}
  end

  @impl true
  def handle_info(:flush, state) do
    write()
    {:noreply, schedule(state)}
  end

  defp schedule(state) do
    Process.send_after(self(), :flush, every())
    state
  end

  defp every do
    :mishka_automation
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:every, 60_000)
  end

  defp write do
    @table
    |> :ets.select([{{:"$1", :_, :_}, [], [:"$1"]}])
    |> Enum.flat_map(&:ets.take(@table, &1))
    |> Enum.group_by(fn {{site_id, _event}, _count, _at} -> site_id end)
    |> Enum.each(fn {site_id, rows} -> write(site_id, rows) end)
  end

  defp write(site_id, rows) do
    counted = Map.new(rows, fn {{_site_id, event}, count, at} -> {event, {count, at}} end)
    events = Map.keys(counted)
    on = SiteClock.today(site_id)

    Trigger
    |> Ash.Query.filter(type == "event" and is_nil(removed_at))
    |> Ash.read!(tenant: site_id, authorize?: false, context: @engine)
    |> Enum.filter(&(&1.settings["event"] in events))
    |> Enum.each(fn trigger ->
      {count, at} = counted[trigger.settings["event"]]

      trigger
      |> Ash.Changeset.for_update(:deep_stopped, %{count: count, at: at, on: on},
        authorize?: false,
        context: @engine
      )
      |> Ash.update!()
    end)
  end
end
