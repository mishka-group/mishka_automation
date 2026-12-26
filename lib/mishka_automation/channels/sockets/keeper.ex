# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Sockets.Keeper do
  @moduledoc """
  Has a connection for each account that should have one, on the node that leads
  (`MishkaAutomation.Channels.Sockets`), and for none anywhere else.

  It compares what should be there with what is, and starts and stops the difference: when this node begins to lead
  or stops, when a person changes an account (`"automation:channel_accounts"`), when a connection that was turned off is
  gone, and once a minute, for a plugin that was switched and for a connection that broke. It talks to no platform,
  reads in a task, and waits for no connection.

  Whether this node leads is Oban's to say: its election is heard as telemetry, and asked for once at the start. The
  answer stands in `leads?/1`, read by every connection before it tries again, with no call.
  """

  use GenServer

  require Ash.Query

  alias MishkaAutomation.{ChannelAccount, Plugins}
  alias MishkaAutomation.Channels.{Accounts, Sockets}
  alias MishkaAutomation.Settings.Switch

  @engine %{private: %{ash_oban?: true}}
  @election [:oban, :peer, :election, :stop]
  @event [:mishka_cms, :automation_channel, :sockets]
  @topic "automation:channel_accounts"
  @every 60_000
  @again [:off, :not_leading]

  @doc false
  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Sockets.keeper(opts[:base]))

  @doc "The event of telemetry after each comparison: how many accounts are `:wanted`, and were `:started` and `:ended`."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "Whether this node keeps the connections of `base`."
  @spec leads?(atom()) :: boolean()
  def leads?(base), do: :persistent_term.get({__MODULE__, base}, false)

  @doc "Leads no more, whatever Oban says from now on, and answers the connections that end for it."
  @spec leave(atom()) :: [pid()]
  def leave(base), do: GenServer.call(Sockets.keeper(base), :leave)

  @impl true
  def init(opts) do
    base = Keyword.fetch!(opts, :base)
    oban = Keyword.get(opts, :oban, Oban)
    handler = {__MODULE__, base}

    :telemetry.detach(handler)

    :ok =
      :telemetry.attach(handler, @election, &__MODULE__.elected/4, %{
        keeper: Sockets.keeper(base),
        oban: oban
      })

    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, @topic)
    state = %{base: base, oban: oban, timer: nil, reading: nil, again?: false, leaves?: false}
    {:ok, state, {:continue, :ask}}
  end

  @doc false
  def elected(_event, _measured, %{conf: %{name: oban}, leader: leads?}, %{
        oban: oban,
        keeper: keeper
      }) do
    if pid = Process.whereis(keeper), do: send(pid, {:leads, leads?})
  end

  def elected(_event, _measured, _another_oban, _config), do: :ok

  @impl true
  def handle_continue(:ask, state), do: {:noreply, leads(state, leader?(state.oban))}

  # Oban starts after this one on some hosts, and tells its first election then.
  defp leader?(oban) do
    is_pid(Oban.Registry.whereis(oban, Oban.Peer)) and Oban.Peer.leader?(oban)
  catch
    :exit, _not_answered -> false
  end

  @impl true
  def handle_call(:leave, _from, %{base: base} = state) do
    pids = for {_id, pid} <- running(base), do: pid
    {:reply, pids, leads(%{state | leaves?: true}, false)}
  end

  @impl true
  def handle_info({:leads, _leads?}, %{leaves?: true} = state), do: {:noreply, state}

  def handle_info({:leads, leads?}, %{base: base} = state) do
    case leads? == leads?(base) do
      true -> {:noreply, state}
      false -> {:noreply, leads(state, leads?)}
    end
  end

  def handle_info({ref, wanted}, %{reading: ref, base: base} = state) do
    Process.demonitor(ref, [:flush])
    if leads?(base), do: compared(wanted, base)
    {:noreply, was_read(state)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _why}, %{reading: ref} = state),
    do: {:noreply, was_read(state)}

  def handle_info(:pass, state), do: {:noreply, pass(state)}
  def handle_info(%Phoenix.Socket.Broadcast{topic: @topic}, state), do: {:noreply, pass(state)}

  def handle_info({:register, _names, _id, pid, _value}, state) do
    Process.monitor(pid)
    {:noreply, state}
  end

  # One that was turned off may be wanted again since. One that broke waits for the next minute.
  def handle_info({:DOWN, _ref, :process, _pid, {:shutdown, {:stopped, why}}}, state)
      when why in @again,
      do: {:noreply, pass(state)}

  def handle_info(_ended_or_told_twice, state), do: {:noreply, state}

  defp leads(%{base: base} = state, leads?) do
    :persistent_term.put({__MODULE__, base}, leads?)
    pass(state)
  end

  defp pass(%{base: base} = state) do
    if state.timer, do: Process.cancel_timer(state.timer)
    new_state = %{state | timer: Process.send_after(self(), :pass, @every)}

    case leads?(base) do
      true ->
        read(new_state)

      false ->
        for {_id, pid} <- running(base), do: send(pid, {:channel_socket, :leave})
        new_state
    end
  end

  # One read at a time, and what changes while it reads is read after it. A database that is away breaks the
  # task alone.
  defp read(%{reading: nil, base: base} = state) do
    task = Task.Supervisor.async_nolink(Sockets.tasks(base), &wanted/0)
    %{state | reading: task.ref, again?: false}
  end

  defp read(state), do: %{state | again?: true}

  defp was_read(%{again?: true} = state), do: pass(%{state | reading: nil})
  defp was_read(state), do: %{state | reading: nil}

  defp running(base),
    do: Registry.select(Sockets.names(base), [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])

  defp compared(wanted, base) do
    running = Map.new(running(base))
    missing = Map.drop(wanted, Map.keys(running))
    over = Map.drop(running, Map.keys(wanted))

    for {_id, pid} <- over, do: send(pid, {:channel_socket, :turn_off})

    # A start asks the platform's module, so it breaks alone if it does.
    for {id, site_id} <- missing do
      Task.Supervisor.start_child(Sockets.tasks(base), Sockets, :start, [site_id, id, base])
    end

    counts = %{wanted: map_size(wanted), started: map_size(missing), ended: map_size(over)}
    :telemetry.execute(@event, counts, %{keeper: base})
  end

  # The accounts of every site that should have a connection now, each with its site.
  defp wanted do
    for platform <- Plugins.all(:platforms),
        keys = ways(platform),
        keys != [],
        {id, site_id} <- accounts(Plugins.key(platform), keys),
        Switch.on?(site_id) and Accounts.on?(platform, site_id),
        into: %{},
        do: {id, site_id}
  end

  defp accounts(platform, keys) do
    first? = nil in keys

    ChannelAccount
    |> Ash.Query.for_read(:engine_read, %{}, context: @engine)
    |> Ash.Query.filter(platform == ^platform and state in [:connected, :paused])
    |> Ash.Query.filter(way in ^Enum.reject(keys, &is_nil/1) or (^first? and is_nil(way)))
    |> Ash.Query.filter(not exists(socket, state == :stopped))
    |> Ash.Query.select([:id, :site_id])
    |> Ash.stream!(batch_size: 500)
    |> Enum.map(&{&1.id, &1.site_id})
  end

  # The keys of the ways that keep a connection. An account that chose none listens in the first.
  defp ways(platform) do
    case :socket in Plugins.values(platform).listens and function_exported?(platform, :listen, 2) do
      true -> platform |> Accounts.words(Ash.UUIDv7.generate()) |> kept_ways()
      false -> []
    end
  end

  defp kept_ways(%{ways: [first | _rest] = ways}) do
    keys = for %{listens: :socket, key: key} <- ways, do: key
    if first.listens == :socket, do: [nil | keys], else: keys
  end
end
