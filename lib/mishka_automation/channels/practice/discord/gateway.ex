# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.Discord.Gateway do
  @moduledoc """
  The practice chat playing the other end of Discord's kept connection (#51), in this node and with no
  network: it is the wire (`MishkaAutomation.Channels.Discord.Gateway.Wire`) of every application made in the practice chat
  (`MishkaAutomation.Channels.Practice.Discord`), and Discord behind it.

  It is written from Discord's documentation, and keeps Discord's rules: it says Hello, answers each heartbeat,
  lets a token sign in once on a connection and a number of times a day, gives every event of a session its
  place, and tells again what a session missed when it is resumed.

  A person or a test plays the rest: `tell/3` is something that happens, `act/2` what goes wrong, and `play/2` how it
  behaves from now on. `watch/1` sends the caller `{:discord, note}` for what it saw:

      {:signed_in, intents}     a new session, with its intents
      {:resumed, seq}           a session that goes on after this event
      {:heartbeat, seq}         a heartbeat, with the last event it names
      {:hung_up, code}          the site closed the connection, or its process ended (`nil`)

  A production build has no practice chat to make an application in, so nobody reaches it there.
  """

  @behaviour MishkaAutomation.Channels.Discord.Gateway.Wire

  use GenServer

  alias MishkaAutomation.Channels.Discord.Gateway.Wire
  alias MishkaAutomation.Channels.Practice.World

  @address "practice://discord.gateway/"
  @interval_ms 41_250
  @a_day 1_000
  @day_ms 86_400_000
  @kept 200

  @typedoc "What goes wrong: a wish of Discord's, a goodbye with its number, or a line that breaks."
  @type wrong :: :reconnect | :beat | {:invalid, boolean()} | {:close, pos_integer()} | :drop

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  ## Played by a person or a test

  @doc "`event` happens to the bot with `token`, with the data `data`; how many sessions were told."
  @spec tell(String.t(), String.t(), map()) :: non_neg_integer()
  def tell(token, event, data),
    do: GenServer.call(__MODULE__, {:tell, number(token), event, data})

  @doc "Something goes wrong on every open connection of the bot with `token`."
  @spec act(String.t(), wrong()) :: :ok
  def act(token, wrong), do: GenServer.call(__MODULE__, {:act, number(token), wrong})

  @doc """
  How Discord behaves to the bot with `token` from now on: `interval:` of the heartbeats in milliseconds,
  `answers?:` whether it answers them, `left:` how many sign-ins are left today and `again_ms:` when they are full
  again, `refuses:` a number every sign-in is closed with, or nil, and `shut?:` whether nobody can connect.
  """
  @spec play(String.t(), keyword()) :: :ok
  def play(token, how), do: GenServer.call(__MODULE__, {:play, number(token), Map.new(how)})

  @doc "Sends the caller what the bot with `token` does on its connection."
  @spec watch(String.t()) :: :ok
  def watch(token), do: GenServer.call(__MODULE__, {:play, number(token), %{watcher: self()}})

  @doc "How many connections the bot with `token` has open."
  @spec open_count(String.t()) :: non_neg_integer()
  def open_count(token), do: GenServer.call(__MODULE__, {:open_count, number(token)})

  @doc "What `GET /gateway/bot` answers the bot with `token`."
  @spec told(String.t()) :: map()
  def told(token) do
    app = GenServer.call(__MODULE__, {:app, number(token)})

    %{
      "url" => @address <> number(token),
      "shards" => 1,
      "session_start_limit" => %{
        "total" => @a_day,
        "remaining" => app.left,
        "reset_after" => app.again_ms,
        "max_concurrency" => 1
      }
    }
  end

  defp number(token) do
    {:ok, %{id: number}} = World.bot(token)
    number
  end

  ## The wire

  @impl Wire
  def trusted?(@address <> _number), do: true
  def trusted?(_another), do: false

  @impl Wire
  def open(@address <> rest) do
    [number | _version] = String.split(rest, "/")
    GenServer.call(__MODULE__, {:open, number})
  end

  # The address of the real Discord leads nowhere from here.
  def open(_another), do: {:error, :no_network}

  @impl Wire
  def write(link, text) do
    :ok = GenServer.cast(__MODULE__, {:said, link, text})
    {:ok, link}
  end

  @impl Wire
  def heard(link, {:practice_discord, link, :dropped}), do: {:error, :dropped}
  def heard(link, {:practice_discord, link, frame}), do: {:ok, link, [frame]}
  def heard(_link, _another), do: :unknown

  @impl Wire
  def close(link, code), do: GenServer.cast(__MODULE__, {:closed, link, code})

  ## Discord

  @impl GenServer
  def init(_none), do: {:ok, %{apps: %{}, links: %{}, sessions: %{}}}

  @impl GenServer
  def handle_call({:open, number}, {pid, _tag}, state) do
    case app(state, number) do
      %{shut?: true} -> {:reply, {:error, :shut}, state}
      app -> opened(app, number, pid, state)
    end
  end

  def handle_call({:play, number, how}, _from, state),
    do: {:reply, :ok, put_in(state.apps[number], Map.merge(app(state, number), how))}

  def handle_call({:app, number}, _from, state), do: {:reply, app(state, number), state}

  def handle_call({:open_count, number}, _from, state),
    do: {:reply, state |> links(number) |> length(), state}

  def handle_call({:tell, number, event, data}, _from, state) do
    ids = for {id, %{number: ^number}} <- state.sessions, do: id
    {:reply, length(ids), Enum.reduce(ids, state, &happens(&2, &1, event, data))}
  end

  def handle_call({:act, number, wrong}, _from, state),
    do: {:reply, :ok, state |> links(number) |> Enum.reduce(state, &goes_wrong(&2, &1, wrong))}

  @impl GenServer
  def handle_cast({:said, link, text}, state) when is_map_key(state.links, link) do
    %{"op" => op, "d" => data} = JSON.decode!(text)
    {:noreply, said(op, data, link, state)}
  end

  def handle_cast({:closed, link, code}, state) when is_map_key(state.links, link) do
    note(state, state.links[link].number, {:hung_up, code})
    Process.demonitor(link, [:flush])
    {:noreply, state |> ended(link, code) |> unlinked(link)}
  end

  def handle_cast(_of_a_closed_one, state), do: {:noreply, state}

  @impl GenServer
  def handle_info({:DOWN, link, :process, _pid, _reason}, state)
      when is_map_key(state.links, link) do
    note(state, state.links[link].number, {:hung_up, nil})
    {:noreply, unlinked(state, link)}
  end

  def handle_info(_late, state), do: {:noreply, state}

  defp opened(app, number, pid, state) do
    link = Process.monitor(pid)
    new_state = put_in(state.links[link], %{pid: pid, number: number, session: nil})
    send_frame(new_state, link, %{"op" => 10, "d" => %{"heartbeat_interval" => app.interval}})
    {:reply, {:ok, link}, new_state}
  end

  ## What the site says

  defp said(1, seq, link, state) do
    %{number: number} = state.links[link]
    note(state, number, {:heartbeat, seq})
    if app(state, number).answers?, do: send_frame(state, link, %{"op" => 11})
    state
  end

  defp said(2, data, link, state) do
    case state.links[link] do
      %{session: nil, number: number} -> signed_in(data, number, link, state)
      _twice -> bye(state, link, 4_005)
    end
  end

  defp said(6, %{"token" => token, "session_id" => id, "seq" => seq}, link, state) do
    %{number: number} = state.links[link]
    note(state, number, {:resumed, seq})

    case state.sessions do
      _any when not is_integer(seq) -> bye(state, link, 4_007)
      %{^id => %{number: ^number} = session} -> resumed(state, link, id, session, seq, token)
      _gone -> sent(state, link, %{"op" => 9, "d" => false})
    end
  end

  defp said(_op, _data, link, state), do: bye(state, link, 4_001)

  defp signed_in(%{"token" => token, "intents" => intents}, number, link, state) do
    app = app(state, number)
    state = put_in(state.apps[number], %{app | left: app.left - 1})
    note(state, number, {:signed_in, intents})

    cond do
      app.refuses -> bye(state, link, app.refuses)
      not known?(token, number) -> bye(state, link, 4_004)
      true -> new_session(state, link, number)
    end
  end

  defp known?(token, number),
    do: match?({:ok, %{id: ^number, answers: how}} when how != :denied, World.bot(token))

  defp new_session(state, link, number) do
    id = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

    ready = %{
      "v" => 10,
      "session_id" => id,
      "resume_gateway_url" => @address <> number,
      "user" => %{"id" => me(number), "bot" => true},
      "guilds" => []
    }

    state = put_in(state.sessions[id], %{number: number, seq: 0, events: []})
    happens(put_in(state.links[link].session, id), id, "READY", ready)
  end

  defp resumed(state, link, id, session, seq, token) do
    case known?(token, session.number) do
      true ->
        state = put_in(state.links[link].session, id)

        for {place, frame} <- Enum.reverse(session.events),
            place > seq,
            do: send_frame(state, link, frame)

        happens(state, id, "RESUMED", %{})

      false ->
        bye(state, link, 4_004)
    end
  end

  @doc "The id of the bot with the number `number`, which a mention names."
  @spec me(String.t()) :: String.t()
  def me(number), do: "12000000001" <> number

  ## What happens

  defp happens(state, id, event, data) do
    session = state.sessions[id]
    seq = session.seq + 1
    frame = %{"op" => 0, "t" => event, "s" => seq, "d" => data}

    for {link, %{session: ^id}} <- state.links, do: send_frame(state, link, frame)

    put_in(state.sessions[id], %{
      session
      | seq: seq,
        events: Enum.take([{seq, frame} | session.events], @kept)
    })
  end

  defp goes_wrong(state, link, :reconnect), do: sent(state, link, %{"op" => 7, "d" => nil})
  defp goes_wrong(state, link, :beat), do: sent(state, link, %{"op" => 1, "d" => nil})

  defp goes_wrong(state, link, {:invalid, again?}) do
    state
    |> sent(link, %{"op" => 9, "d" => again?})
    |> then(&if(again?, do: &1, else: forgotten(&1, link)))
  end

  defp goes_wrong(state, link, {:close, code}), do: bye(state, link, code)

  defp goes_wrong(state, link, :drop) do
    Kernel.send(state.links[link].pid, {:practice_discord, link, :dropped})
    unlinked(state, link)
  end

  defp bye(state, link, code) do
    Kernel.send(state.links[link].pid, {:practice_discord, link, {:closed, code}})
    state = if code in [4_007, 4_009], do: forgotten(state, link), else: state
    unlinked(state, link)
  end

  # A goodbye with one of these two ends the session, and any other keeps it for a while.
  defp ended(state, link, code) when code in [1_000, 1_001], do: forgotten(state, link)
  defp ended(state, _link, _code), do: state

  defp forgotten(state, link),
    do: %{state | sessions: Map.delete(state.sessions, state.links[link].session)}

  defp unlinked(state, link), do: %{state | links: Map.delete(state.links, link)}

  defp sent(state, link, frame) do
    send_frame(state, link, frame)
    state
  end

  defp send_frame(state, link, frame) do
    Kernel.send(
      state.links[link].pid,
      {:practice_discord, link, {:text, JSON.encode!(frame)}}
    )
  end

  defp links(state, number), do: for({link, %{number: ^number}} <- state.links, do: link)

  defp app(state, number) do
    Map.get(state.apps, number, %{
      interval: @interval_ms,
      answers?: true,
      left: @a_day,
      again_ms: @day_ms,
      refuses: nil,
      shut?: false,
      watcher: nil
    })
  end

  defp note(state, number, note) do
    watcher = app(state, number).watcher
    if watcher, do: Kernel.send(watcher, {:discord, note})
  end
end
