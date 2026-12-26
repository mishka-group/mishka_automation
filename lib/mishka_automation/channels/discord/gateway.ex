# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Gateway do
  @moduledoc """
  The kept connection of one Discord account (#51, ADR 0095): Discord tells a mention and a direct message
  over nothing else. One process for one account, which owns its wire
  (`MishkaAutomation.Channels.Discord.Gateway.Wire`), its heartbeat and its place in Discord's row of events.

  ```
  waiting -> greeting -> signing -> ready
     ^                                |
     +------- it broke off -----------+      resting: no sign-in is left today      or it ends
  ```

    * **It goes on where it stopped.** What drops is resumed with the session it has, and Discord tells again
      what was missed. A new session is asked for only when there is none, or when Discord took it back.
    * **It never signs in too often.** Before a new session Discord is asked how many are left
      (`MishkaAutomation.Channels.Discord.Api.gateway/1`), and under 100 it rests until the count starts again:
      an application that passes its 1,000 a day loses its token. Between two tries it waits, longer each time.
    * **It tries nothing that cannot work.** A token Discord does not know, too many servers for one
      connection, or an intent it does not allow ends the process with the reason.
    * **It hands on a message to the bot** (`MishkaAutomation.Channels.Discord.Gateway.Payload.for_us?/2`) and drops
      every other event unread.
    * **It is never late for its heartbeat.** Each message is handed on in a task, 20 at a time and up to 200
      waiting; past those it is dropped and counted. On its way out it waits for the tasks it started.
    * **It has its session kept** (`:keep`) once it signed in, every 30 seconds while something came, and last on its way
      out. What is kept is never past a message that was not handed on yet, so Discord tells that one again.
    * **It opens the token for one frame** and keeps it nowhere: not in its state, not in a log, not in the report
      of a crash.

  ## Options

  They are those of `MishkaAutomation.Channels.Sockets`. `:secrets` answers the `token` of the account; `:hear` is handed
  each message, as the body of a request (`MishkaAutomation.Channels.Discord.Written.body/2`), in a task of the
  supervisor `:tasks`; `:told` hears how it stands; `:leads?` says whether this node is the one that
  keeps the connections, asked as it starts and before each try; `:session` is what `:keep` was last handed, by whichever node: where to go on.
  `:wire` and `:pauses` (in milliseconds) are for a stand-in.

  ## Telemetry

  `[:mishka_cms, :automation_channel, :socket]` when its state changes and after each try, with `:wait_ms` until its next try, and
  `:site_id`, `:account_id`, `:platform`, `:state`, `:why` and the `:code` Discord closed it with. The states are `:connecting`, `:ready`,
  `:reconnecting`, `:resting` and `:stopped`.

  `[:mishka_cms, :automation_channel, :socket_dropped]` with `:count` for a message that was not handed on, and
  the first three of these.
  """

  @behaviour :gen_statem

  alias MishkaAutomation.Channels.Discord.{Api, Written}
  alias MishkaAutomation.Channels.Discord.Gateway.{Payload, Wire}

  require Logger

  @event [:mishka_cms, :automation_channel, :socket]
  @dropped [:mishka_cms, :automation_channel, :socket_dropped]
  @first "wss://gateway.discord.gg"
  @version "/?v=10&encoding=json"

  # Not 1000 and not 1001, which would end the session at Discord.
  @back_soon 4_000
  @for_good 1_000

  @a_minute 60_000
  @few_left 100
  @at_once 20
  @most_waiting 200
  @last_words_ms 3_500
  @last_place_ms 1_000
  @pauses %{
    first: 1_000,
    most: 300_000,
    again: 5_000,
    steady: 60_000,
    answer: 20_000,
    keep: 30_000
  }

  @stops %{
    4_004 => :token,
    4_010 => :ours,
    4_011 => :servers,
    4_012 => :ours,
    4_013 => :ours,
    4_014 => :intents
  }
  @new_session [4_007, 4_009]

  @enforce_keys [:site_id, :account_id, :secrets, :hear, :tasks]
  defstruct @enforce_keys ++
              [
                :link,
                :session,
                :interval,
                :ready_at,
                :code,
                :warned_at,
                leads?: &__MODULE__.alone/0,
                told: &__MODULE__.nobody/1,
                keep: &__MODULE__.nobody/1,
                wire: Wire.Mint,
                pauses: @pauses,
                answered?: true,
                tries: 0,
                kept: nil,
                keeping: nil,
                running: %{},
                waiting: :queue.new()
              ]

  @typedoc "Why a connection ended for good."
  @type why :: :token | :servers | :intents | :ours | :not_leading | :off

  @doc "The telemetry event of a change of its state."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The telemetry event of a message that was not handed on."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @doc false
  def alone, do: true
  @doc false
  def nobody(_what), do: :ok

  @doc false
  def child_spec(opts),
    do: %{
      id: {__MODULE__, opts[:account_id]},
      start: {__MODULE__, :start_link, [opts]},
      restart: :temporary,
      shutdown: 6_000
    }

  @doc "Starts the connection of one account, see the moduledoc."
  @spec start_link(keyword()) :: :gen_statem.start_ret()
  def start_link(opts) do
    case Keyword.pop(opts, :name) do
      {nil, opts} -> :gen_statem.start_link(__MODULE__, opts, [])
      {name, opts} -> :gen_statem.start_link(name, __MODULE__, opts, [])
    end
  end

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)

    # Neither its messages nor its memory are in a crash dump or in what another process may ask of it.
    Process.flag(:sensitive, true)
    {pauses, opts} = Keyword.pop(opts, :pauses, %{})
    session = Payload.kept(opts[:session])

    data =
      struct!(
        __MODULE__,
        Keyword.merge(opts, pauses: Map.merge(@pauses, pauses), session: session, kept: session)
      )

    # Its name is taken by now, so a node that stops leading either finds it or is heard here.
    case data.leads?.() do
      true -> {:ok, :waiting, report(data, :connecting, nil), {:state_timeout, 0, :open}}
      false -> :ignore
    end
  end

  @impl true
  def handle_event(:state_timeout, :open, _waiting_or_resting, data) do
    case data.leads?.() do
      true -> data |> address() |> opened(data)
      false -> stop(data, :not_leading)
    end
  end

  def handle_event(:state_timeout, :silent, _state, data), do: lost(data, :silent)

  # A connection that did not answer the last one is dead, though nothing says so.
  def handle_event({:timeout, :beat}, _name, _state, %{answered?: false} = data),
    do: lost(data, :silent)

  def handle_event({:timeout, :beat}, _name, _state, data), do: beat(data)

  def handle_event({:timeout, :keep}, _due, _state, data),
    do: {:keep_state, keep(data), {{:timeout, :keep}, data.pauses.keep, :keep}}

  # Frames of a wire that is gone.
  def handle_event(:internal, {:frame, _frame}, _state, %{link: nil}), do: :keep_state_and_data

  def handle_event(:internal, {:frame, {:closed, code}}, _state, data), do: closed(data, code)

  def handle_event(:internal, {:frame, {:text, text}}, state, data) do
    case Payload.read(text) do
      {:ok, frame} -> told(frame, state, data)
      :error -> lost(data, :unreadable)
    end
  end

  # A person turned it off, so Discord may forget the session.
  def handle_event(:info, {:channel_socket, :turn_off}, _state, data) do
    :ok = hang_up(data, @for_good)
    stop(%{data | link: nil, session: nil, kept: nil}, :off)
  end

  def handle_event(:info, {:channel_socket, :leave}, _state, data), do: stop(data, :not_leading)

  def handle_event(:info, {:EXIT, _of_the_wire, _reason}, _state, _data), do: :keep_state_and_data

  # One that could not be kept is tried again when the next one is due.
  def handle_event(:info, {ref, answer}, _state, %{keeping: {%{ref: ref}, place}} = data) do
    Process.demonitor(ref, [:flush])
    kept = if answer == :ok, do: place, else: data.kept
    {:keep_state, %{data | keeping: nil, kept: kept}}
  end

  def handle_event(
        :info,
        {:DOWN, ref, _, _, _},
        _state,
        %{keeping: {%{ref: ref}, _place}} = data
      ),
      do: {:keep_state, %{data | keeping: nil}}

  def handle_event(:info, {ref, _kept}, _state, data) when is_map_key(data.running, ref) do
    Process.demonitor(ref, [:flush])
    {:keep_state, next_one(data, ref)}
  end

  def handle_event(:info, {:DOWN, ref, :process, _pid, _reason}, _state, data)
      when is_map_key(data.running, ref),
      do: {:keep_state, next_one(data, ref)}

  def handle_event(:info, _late, _state, %{link: nil}), do: :keep_state_and_data

  def handle_event(:info, message, _state, data) do
    case data.wire.heard(data.link, message) do
      {:ok, link, frames} ->
        {:keep_state, %{data | link: link},
         Enum.map(frames, &{:next_event, :internal, {:frame, &1}})}

      # Going on would have Discord send the same text again.
      {:error, :too_big} ->
        lost(%{data | session: nil}, :too_big)

      {:error, _reason} ->
        lost(data, :dropped)

      :unknown ->
        :keep_state_and_data
    end
  end

  ## Opening

  defp address(%{session: %{url: url}, wire: wire} = data) do
    case wire.trusted?(url) do
      true -> {:ok, url}
      false -> asked(data)
    end
  end

  defp address(data), do: asked(data)

  defp asked(data), do: with_token(data, &(&1 |> Api.gateway() |> left(data)))

  # Going on with a session is no sign-in, so it needs none left.
  defp left({:ok, %{"url" => url, "session_start_limit" => limit}}, data) do
    cond do
      is_nil(data.session) and limit["remaining"] < @few_left -> {:rest, limit["reset_after"]}
      data.wire.trusted?(url) -> {:ok, url}
      true -> {:ok, @first}
    end
  end

  defp left({:refused, 401, _code}, _data), do: {:stop, :token}
  defp left({:wait, seconds}, _data), do: {:wait, seconds * 1_000}
  defp left(_not_answered, _data), do: {:wait, 0}

  defp opened({:ok, url}, data) do
    case data.wire.open(String.trim_trailing(url, "/") <> @version) do
      {:ok, link} ->
        {:next_state, :greeting, %{data | link: link, answered?: true},
         {:state_timeout, data.pauses.answer, :silent}}

      {:error, _reason} ->
        data |> elsewhere() |> lost(:unreachable)
    end
  end

  defp opened({:rest, ms}, data) do
    ms = max(ms, data.pauses.first)
    {:next_state, :resting, report(data, :resting, :few_left, ms), {:state_timeout, ms, :open}}
  end

  defp opened({:wait, ms}, data), do: lost(data, :unreachable, ms)
  defp opened({:stop, why}, data), do: stop(data, why)

  # An address of a session that leads nowhere is asked for anew.
  defp elsewhere(%{session: nil} = data), do: data
  defp elsewhere(data), do: put_in(data.session.url, nil)

  ## What Discord tells

  defp told(%{op: 10, d: %{"heartbeat_interval" => ms}}, :greeting, data)
       when is_integer(ms) and ms > 0 do
    case sign_in(data) do
      {:ok, link} ->
        {:next_state, :signing, %{data | link: link, interval: ms},
         [
           {{:timeout, :beat}, round(ms * :rand.uniform()), :beat},
           {:state_timeout, data.pauses.answer, :silent}
         ]}

      {:error, _reason} ->
        lost(data, :dropped)

      {:stop, why} ->
        stop(data, why)
    end
  end

  defp told(%{op: 11}, _state, data), do: {:keep_state, %{data | answered?: true}}
  defp told(%{op: 1}, _state, %{interval: ms} = data) when is_integer(ms), do: beat(data)
  defp told(%{op: 7}, _state, data), do: lost(data, :asked)
  defp told(%{op: 9, d: true}, _state, data), do: lost(data, :session, data.pauses.again)

  # Discord takes one new session in five seconds.
  defp told(%{op: 9}, _state, data),
    do: lost(%{data | session: nil}, :session, data.pauses.again)

  defp told(%{op: 0, t: "READY", d: ready, s: seq}, :signing, data) do
    case Payload.session(ready, seq) do
      {:ok, session} -> ready(%{data | session: session})
      :error -> lost(data, :unreadable)
    end
  end

  defp told(%{op: 0, t: "RESUMED"} = frame, :signing, data), do: data |> passed(frame) |> ready()

  defp told(%{op: 0, t: "MESSAGE_CREATE", d: message} = frame, _state, %{session: %{}} = data) do
    new_data =
      if Payload.for_us?(message, data.session.me),
        do: hand_on(data, {Written.body(message, data.session.me), frame.s}),
        else: data

    {:keep_state, passed(new_data, frame)}
  end

  defp told(%{op: 0} = frame, _state, %{session: %{}} = data),
    do: {:keep_state, passed(data, frame)}

  defp told(_another, _state, _data), do: :keep_state_and_data

  defp passed(data, %{s: seq}) when is_integer(seq), do: put_in(data.session.seq, seq)
  defp passed(data, _no_place), do: data

  defp ready(data) do
    new_data = %{data | ready_at: System.monotonic_time(:millisecond)}
    {:next_state, :ready, report(new_data, :ready, nil), {{:timeout, :keep}, 0, :keep}}
  end

  ## What it hands on

  # Each message goes with its place in Discord's row.
  defp hand_on(data, {body, seq}) when map_size(data.running) < @at_once do
    task = in_task(data, body)
    put_in(data.running[task.ref], {task, seq})
  end

  defp hand_on(data, one) do
    case :queue.len(data.waiting) < @most_waiting do
      true -> %{data | waiting: :queue.in(one, data.waiting)}
      false -> dropped(data)
    end
  end

  defp in_task(%{hear: hear, tasks: tasks}, body),
    do: Task.Supervisor.async_nolink(tasks, fn -> hear.(body) end)

  defp next_one(data, ref) do
    data = %{data | running: Map.delete(data.running, ref)}

    case :queue.out(data.waiting) do
      {{:value, one}, waiting} -> hand_on(%{data | waiting: waiting}, one)
      {:empty, _none} -> data
    end
  end

  # Each one is counted; the log says it once a minute at most.
  defp dropped(%{warned_at: warned_at} = data) do
    :telemetry.execute(@dropped, %{count: 1}, about(data))
    now = System.monotonic_time(:millisecond)

    if is_nil(warned_at) or now - warned_at >= @a_minute do
      Logger.warning(
        "The account #{data.account_id} hears more from Discord than this site can keep at once. Some messages are left out."
      )

      %{data | warned_at: now}
    else
      data
    end
  end

  ## Where it would go on

  defp keep(%{keeping: nil} = data) do
    case place(data) do
      place when place == data.kept ->
        data

      place ->
        %{
          data
          | keeping:
              {Task.Supervisor.async_nolink(data.tasks, fn -> data.keep.(place) end), place}
        }
    end
  end

  defp keep(data), do: data

  # Before the oldest message that is not handed on yet.
  defp place(%{session: nil}), do: nil

  defp place(%{session: session} = data) do
    under_way = for {_ref, {_task, seq}} <- data.running, is_integer(seq), do: seq
    waiting = for {_body, seq} <- :queue.to_list(data.waiting), is_integer(seq), do: seq

    case under_way ++ waiting do
      [] -> session
      seqs -> %{session | seq: Enum.min(seqs) - 1}
    end
  end

  ## What it says

  defp sign_in(data) do
    with_token(data, fn token ->
      frame =
        case data.session do
          nil -> Payload.identify(token)
          session -> Payload.resume(token, session)
        end

      data.wire.write(data.link, frame)
    end)
  end

  # An error in here may name the token, and its trace too, so neither goes on as it is.
  defp with_token(data, fun) do
    case data.secrets.() do
      %{token: token} when is_binary(token) -> fun.(token)
      _gone -> {:stop, :token}
    end
  rescue
    error ->
      reraise "#{inspect(error.__struct__)} while the token of the account was used",
              Plug.Crypto.prune_args_from_stacktrace(__STACKTRACE__)
  end

  defp beat(data) do
    case data.wire.write(data.link, Payload.heartbeat(data.session && data.session.seq)) do
      {:ok, link} ->
        {:keep_state, %{data | link: link, answered?: false},
         {{:timeout, :beat}, data.interval, :beat}}

      {:error, _reason} ->
        lost(data, :dropped)
    end
  end

  ## When it breaks off

  defp closed(data, code), do: ended(%{data | code: code}, code)

  defp ended(data, code) when is_map_key(@stops, code) do
    if @stops[code] == :ours,
      do:
        Logger.error(
          "Discord closed the connection of the account #{data.account_id} with #{code}."
        )

    data |> hung_up() |> stop(@stops[code])
  end

  defp ended(data, code) when code in @new_session, do: lost(%{data | session: nil}, :closed)
  defp ended(data, nil), do: lost(data, :dropped)
  defp ended(data, _code), do: lost(data, :closed)

  defp lost(data, why, at_least \\ 0) do
    data = data |> hung_up() |> steadied()
    ms = max(at_least, pause(data.tries, data.pauses))
    new_data = %{data | tries: data.tries + 1, ready_at: nil}

    {:next_state, :waiting, report(new_data, :reconnecting, why, ms),
     [{{:timeout, :beat}, :cancel}, {:state_timeout, ms, :open}]}
  end

  # What held for a minute was no broken loop, and the next try comes soon.
  defp steadied(%{ready_at: nil} = data), do: data

  defp steadied(data) do
    case System.monotonic_time(:millisecond) - data.ready_at >= data.pauses.steady do
      true -> %{data | tries: 0}
      false -> data
    end
  end

  # Half of it is by chance, so that the connections of a node do not come back in one moment.
  defp pause(tries, pauses) do
    longest = min(pauses.most, pauses.first * Integer.pow(2, min(tries, 20)))
    div(longest, 2) + :rand.uniform(div(longest, 2) + 1) - 1
  end

  defp hung_up(data) do
    :ok = hang_up(data, @back_soon)
    %{data | link: nil}
  end

  defp hang_up(%{link: nil}, _code), do: :ok
  defp hang_up(data, code), do: data.wire.close(data.link, code)

  defp stop(data, why) do
    data = data |> hung_up() |> report(:stopped, why)
    {:stop, {:shutdown, {:stopped, why}}, data}
  end

  @impl true
  def terminate(_reason, _state, data) do
    :ok = hang_up(data, @back_soon)

    late = for {body, seq} <- :queue.to_list(data.waiting), do: {in_task(data, body), seq}
    all = Map.values(data.running) ++ late
    ended = all |> Enum.map(&elem(&1, 0)) |> Task.yield_many(@last_words_ms)

    left =
      for {{task, seq}, {_task, nil}} <- Enum.zip(all, ended),
          into: %{},
          do: {task.ref, {task, seq}}

    last_place(%{data | running: left, waiting: :queue.new()})
  end

  # One that is on its way would come after this one.
  defp last_place(%{keeping: {task, place}} = data) do
    kept = if Task.yield(task, @last_place_ms) == {:ok, :ok}, do: place, else: data.kept
    last_place(%{data | keeping: nil, kept: kept})
  end

  defp last_place(data) do
    with %{keeping: {task, _place}} <- keep(data), do: Task.yield(task, @last_place_ms)
  end

  @doc false
  @impl true
  def format_status(status) do
    Map.new(status, fn
      {:data, %__MODULE__{} = data} ->
        {:data, Map.take(data, [:site_id, :account_id, :tries])}

      {kept, _held} when kept in [:queue, :postponed, :log] ->
        {kept, []}

      another ->
        another
    end)
  end

  defp report(data, state, why, wait_ms \\ 0) do
    stands = %{state: state, why: why, code: data.code}
    :telemetry.execute(@event, %{wait_ms: wait_ms}, Map.merge(about(data), stands))
    :ok = data.told.(Map.put(stands, :wait_ms, wait_ms))
    %{data | code: nil}
  end

  defp about(data),
    do: %{site_id: data.site_id, account_id: data.account_id, platform: "discord"}
end
