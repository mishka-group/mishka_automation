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
    * **It opens the token for one frame** and keeps it nowhere: not in its state, not in a log, not in the report
      of a crash.

  ## Options

  `:site_id` and `:account_id` say whose it is; `:token` is a function that answers the token of the account, or
  nil; `:hear` is handed each message, and answers at once; `:leads?` says whether this node is the one that
  keeps the connections, asked before each try; `:session` is where another process of this account stopped.
  `:wire` and `:pauses` (in milliseconds) are for a stand-in.

  ## Telemetry

  `[:mishka_cms, :automation_channel, :socket]` when its state changes and after each try, with `:wait_ms` until its next try, and
  `:site_id`, `:account_id`, `:platform`, `:state` and `:why`. The states are `:connecting`, `:ready`,
  `:reconnecting`, `:resting` and `:stopped`.
  """

  @behaviour :gen_statem

  alias MishkaAutomation.Channels.Discord.Api
  alias MishkaAutomation.Channels.Discord.Gateway.{Payload, Wire}

  require Logger

  @event [:mishka_cms, :automation_channel, :socket]
  @first "wss://gateway.discord.gg"
  @version "/?v=10&encoding=json"

  # Not 1000 and not 1001, which would end the session at Discord.
  @back_soon 4_000
  @for_good 1_000

  @few_left 100
  @pauses %{first: 1_000, most: 300_000, again: 5_000, steady: 60_000, answer: 20_000}

  @stops %{
    4_004 => :token,
    4_010 => :ours,
    4_011 => :servers,
    4_012 => :ours,
    4_013 => :ours,
    4_014 => :intents
  }
  @new_session [4_007, 4_009]

  @enforce_keys [:site_id, :account_id, :token, :hear]
  defstruct @enforce_keys ++
              [
                :link,
                :session,
                :interval,
                :ready_at,
                leads?: &__MODULE__.alone/0,
                wire: Wire.Mint,
                pauses: @pauses,
                answered?: true,
                tries: 0
              ]

  @typedoc "Why a connection ended for good."
  @type why :: :token | :servers | :intents | :ours | :not_leading | :off

  @doc "The telemetry event of a change of its state."
  @spec event() :: [atom()]
  def event, do: @event

  @doc false
  def alone, do: true

  @doc false
  def child_spec(opts),
    do: %{
      id: {__MODULE__, opts[:account_id]},
      start: {__MODULE__, :start_link, [opts]},
      restart: :temporary,
      shutdown: 5_000
    }

  @doc "Starts the connection of one account, see the moduledoc."
  @spec start_link(keyword()) :: :gen_statem.start_ret()
  def start_link(opts) do
    {server, opts} = Keyword.pop(opts, :server_opts, [])
    :gen_statem.start_link(__MODULE__, opts, server)
  end

  @doc "Ends the connection for good, as a person who turned it off: Discord forgets the session."
  @spec turn_off(pid()) :: :ok
  def turn_off(pid), do: :gen_statem.cast(pid, :turn_off)

  @impl true
  def callback_mode, do: :handle_event_function

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)

    # Neither its messages nor its memory are in a crash dump or in what another process may ask of it.
    Process.flag(:sensitive, true)
    {pauses, opts} = Keyword.pop(opts, :pauses, %{})
    data = struct!(__MODULE__, Keyword.put(opts, :pauses, Map.merge(@pauses, pauses)))
    {:ok, :waiting, report(data, :connecting, nil), {:state_timeout, 0, :open}}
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

  # Frames of a wire that is gone.
  def handle_event(:internal, {:frame, _frame}, _state, %{link: nil}), do: :keep_state_and_data

  def handle_event(:internal, {:frame, {:closed, code}}, _state, data), do: closed(data, code)

  def handle_event(:internal, {:frame, {:text, text}}, state, data) do
    case Payload.read(text) do
      {:ok, frame} -> told(frame, state, data)
      :error -> lost(data, :unreadable)
    end
  end

  def handle_event(:cast, :turn_off, _state, data) do
    :ok = hang_up(data, @for_good)
    stop(%{data | link: nil, session: nil}, :off)
  end

  def handle_event(:info, {:EXIT, _of_the_wire, _reason}, _state, _data), do: :keep_state_and_data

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
    if Payload.for_us?(message, data.session.me), do: :ok = data.hear.(message)
    {:keep_state, passed(data, frame)}
  end

  defp told(%{op: 0} = frame, _state, %{session: %{}} = data),
    do: {:keep_state, passed(data, frame)}

  defp told(_another, _state, _data), do: :keep_state_and_data

  defp passed(data, %{s: seq}) when is_integer(seq), do: put_in(data.session.seq, seq)
  defp passed(data, _no_place), do: data

  defp ready(data) do
    new_data = %{data | ready_at: System.monotonic_time(:millisecond)}
    {:next_state, :ready, report(new_data, :ready, nil)}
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
    case data.token.() do
      token when is_binary(token) -> fun.(token)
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

  defp closed(data, code) when is_map_key(@stops, code) do
    if @stops[code] == :ours,
      do:
        Logger.error(
          "Discord closed the connection of the account #{data.account_id} with #{code}."
        )

    data |> hung_up() |> stop(@stops[code])
  end

  defp closed(data, code) when code in @new_session, do: lost(%{data | session: nil}, code)
  defp closed(data, code), do: lost(data, code || :dropped)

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
  def terminate(_reason, _state, data), do: hang_up(data, @back_soon)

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
    :telemetry.execute(@event, %{wait_ms: wait_ms}, %{
      site_id: data.site_id,
      account_id: data.account_id,
      platform: "discord",
      state: state,
      why: why
    })

    data
  end
end
