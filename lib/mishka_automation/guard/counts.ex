# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Counts do
  @moduledoc """
  What the day's limits on words from outside count (#392, `MishkaAutomation.Guard.Limits`): one number for a
  site, a door, a name and a day. The door is a trigger's id, or what else lets words in; the name is who wrote
  them (`MishkaAutomation.Guard.Limits.writer/2`), a chat's room, or the door as a whole. The day is the site's.

  A count is an ETS write in the process of the message, never a query and never a message to this server.

  ## Several servers

  Every five seconds each server adds what it counted to the day's rows (`MishkaAutomation.GuardCount`, one upsert for a
  site) and takes the sums of all servers back. So at most what arrives at the other servers within five seconds passes
  over a limit, and a server that starts again knows a writer's count five seconds after their first message. What
  a door has as a whole is read once, at the first message of the day to it. These limits are against floods and cost. What the words
  may do is `MishkaAutomation.Guard.Floor`, and money has its exact gate in the budgets.

  ## How much it may hold

  Somebody who sends under a new name each time fills no memory: a door keeps 10,000 names a day on a server, and
  every name after them shares one count (`names:`). That is 8 MB for a door that met them all. A day is dropped whole once it is
  over everywhere.

  ## The table

  Each message writes one or two objects of its own key, and hardly any two messages the same one but the
  door's. So it is a `set` with `write_concurrency: :auto`, and has no `read_concurrency`, which the documentation of `ets`
  advises against where reads and writes take turns. With `:auto` its size is slow to ask: never do that for a message.

  ## Options

  `config :mishka_automation, #{inspect(__MODULE__)}, every: 5_000` (milliseconds between two writes) and `names: 10_000`.
  """

  use GenServer

  require Ash.Query
  require Logger

  alias MishkaAutomation.Guard.Known
  alias MishkaAutomation.GuardCount
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.SiteClock

  @table __MODULE__
  @engine %{private: %{ash_oban?: true}}
  @batch 500
  @whole ["all", "held", "money"]
  @others "others"
  @of_a_day [:total, :names, :known, :seen, :first]

  @typedoc "What is counted: the site, the door and the name."
  @type counted :: {String.t(), String.t(), String.t()}

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Counts one more of `counted` while the day has fewer than `most`: `{:ok, count}`, or `:over`, which counts nothing. `most`
  0 is no limit.
  """
  @spec up(counted(), non_neg_integer()) :: {:ok, pos_integer()} | :over
  def up(counted, most) do
    key = key(counted)
    count = bump(key, 1)

    case most == 0 or count <= most do
      true ->
        {:ok, count}

      false ->
        bump(key, -1)
        :over
    end
  end

  @doc "Takes one of `counted` back, as what it was counted for did not go on."
  @spec back(counted()) :: :ok
  def back(counted) do
    counted |> key() |> bump(-1)
    :ok
  end

  @doc "Adds `amount` to the day of `counted`."
  @spec add(counted(), integer()) :: :ok
  def add(_counted, 0), do: :ok

  def add(counted, amount) do
    counted |> key() |> bump(amount)
    :ok
  end

  @doc "How much the day of `counted` has, as this server knows it."
  @spec total(counted()) :: integer()
  def total(counted), do: counted |> key() |> total_of()

  defp total_of(key) do
    case :ets.lookup(@table, {:total, key}) do
      [{_key, total}] -> total
      [] -> 0
    end
  end

  defp bump(key, amount) do
    :ets.update_counter(@table, {:new, key}, amount, {{:new, key}, 0})
    :ets.update_counter(@table, {:total, key}, amount, {{:total, key}, 0})
  end

  @doc """
  Whether `counted` was seen fewer than `most` times today, this time counted in. It is kept on this server alone and written nowhere, for
  what a limit only needs to slow, such as the same text again. `most` 0 is no limit, and so is a door that has as many names
  as it may.
  """
  @spec few?(counted(), non_neg_integer()) :: boolean()
  def few?(_counted, 0), do: true

  def few?({site_id, door, _name} = counted, most) do
    day = SiteClock.today(site_id)
    key = {:seen, Tuple.insert_at(counted, 3, day)}

    case :ets.member(@table, key) or named?({site_id, door, :seen, day}) do
      true -> :ets.update_counter(@table, key, 1, {key, 0}) <= most
      false -> true
    end
  end

  @doc "Whether this is the first time today that `counted` is asked for, on this server."
  @spec first?(counted()) :: boolean()
  def first?(counted), do: :ets.insert_new(@table, {{:first, today(counted)}, true})

  defp today({site_id, _door, _name} = counted),
    do: Tuple.insert_at(counted, 3, SiteClock.today(site_id))

  # The name a count stands under: its own, or the one all share once the door has as many as it may.
  defp key({site_id, door, name} = counted) do
    day = SiteClock.today(site_id)
    :ok = known(site_id, door, day)
    key = Tuple.insert_at(counted, 3, day)

    case name in @whole or :ets.member(@table, {:total, key}) or named?({site_id, door, day}) do
      true -> key
      false -> {site_id, door, @others, day}
    end
  end

  # One more name of a door's day, while it has room for it.
  defp named?(door_day) do
    key = {:names, door_day}
    :ets.update_counter(@table, key, 1, {key, 0}) <= option(:names, 10_000)
  end

  # What the door has as a whole, read once a day on a server.
  defp known(site_id, door, day) do
    case :ets.insert_new(@table, {{:known, {site_id, door, day}}, true}) do
      true -> read(site_id, door, day)
      false -> :ok
    end
  end

  defp read(site_id, door, day) do
    GuardCount
    |> Ash.Query.filter(door == ^door and day == ^day and name in ^@whole)
    |> Ash.Query.select([:name, :count])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.each(fn %{name: name, count: count} ->
      key = {:total, {site_id, door, name, day}}
      :ets.update_counter(@table, key, count, {key, 0})
    end)
  end

  @doc """
  Writes what this server counted now, in the caller, and takes the sums of all servers back: one upsert for a site and
  #{@batch} counts.
  """
  @spec flush() :: :ok
  def flush do
    @table
    |> :ets.select([{{{:new, :"$1"}, :_}, [], [:"$1"]}])
    |> Enum.flat_map(&taken/1)
    |> Enum.group_by(fn {{site_id, _door, _name, _day}, _new, _had} -> site_id end)
    |> Enum.each(&write/1)
  end

  # Taken out of the table in one step, so no two writers add the same.
  defp taken(key) do
    for {_new, amount} <- :ets.take(@table, {:new, key}),
        amount != 0,
        do: {key, amount, total_of(key)}
  end

  # In one order everywhere, so two servers that write the same rows never wait for each other.
  defp write({site_id, counted}) do
    counted
    |> with_whole()
    |> Enum.sort_by(fn {{_site, door, name, day}, _new, _had} ->
      {door, name, Date.to_gregorian_days(day)}
    end)
    |> Enum.chunk_every(@batch)
    |> Enum.each(&written(&1, site_id))
  end

  # A door that counted anything takes back all it has as a whole, what the other servers alone counted too.
  defp with_whole(counted) do
    here = MapSet.new(counted, &elem(&1, 0))

    more =
      for {{site_id, door, _name, day}, _new, _had} <- counted,
          name <- @whole,
          key = {site_id, door, name, day},
          key not in here,
          uniq: true,
          do: {key, 0, total_of(key)}

    counted ++ more
  end

  defp written(counted, site_id) do
    counted
    |> Enum.map(fn {{_site, door, name, day}, new, _had} ->
      %{door: door, name: name, day: day, count: new}
    end)
    |> Ash.bulk_create(GuardCount, :add,
      tenant: site_id,
      context: @engine,
      batch_size: @batch,
      return_records?: true,
      return_errors?: true
    )
    |> case do
      %{status: :success, records: rows} -> learned(counted, rows, site_id)
      %{errors: errors} -> refused(counted, Ash.Error.to_error_class(errors), site_id)
    end
  end

  # The sum of all servers, and what came here since stays on top of it.
  defp learned(counted, rows, site_id) do
    sums = Map.new(rows, &{{site_id, &1.door, &1.name, &1.day}, &1.count})

    for {key, _new, had} <- counted, sum = sums[key], sum != had do
      :ets.update_counter(@table, {:total, key}, sum - had, {{:total, key}, had})
    end

    :ok
  end

  # The site is gone.
  defp refused(_counted, %Ash.Error.Invalid{}, _site_id), do: :ok

  defp refused(counted, error, site_id) do
    for {key, new, _had} <- counted, new != 0 do
      :ets.update_counter(@table, {:new, key}, new, {{:new, key}, 0})
    end

    Logger.warning(
      "Automation could not write #{length(counted)} counts of the day's limits of the site #{site_id}, and tries again: " <>
        Raised.kinds(error)
    )
  end

  @doc "Drops every day that is over on every site, whole."
  @spec forget(Date.t()) :: :ok
  def forget(today \\ Date.utc_today()) do
    oldest = Date.add(today, -1)

    for {kind, key} <- :ets.select(@table, [{{{:"$1", :"$2"}, :_}, [], [{{:"$1", :"$2"}}]}]),
        kind in @of_a_day,
        Date.before?(elem(key, tuple_size(key) - 1), oldest),
        do: :ets.delete(@table, {kind, key})

    :ok
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: :auto])
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Known.topic())
    {:ok, schedule(Date.utc_today())}
  end

  @impl true
  def handle_info(:flush, day) do
    flush()
    today = Date.utc_today()
    if today != day, do: forget(today)
    {:noreply, schedule(today)}
  end

  def handle_info({:known_writers, trigger_id}, day) do
    :ok = Known.forget(trigger_id)
    {:noreply, day}
  end

  defp schedule(day) do
    Process.send_after(self(), :flush, option(:every, 5_000))
    day
  end

  defp option(name, default),
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(name, default)
end
