# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.World do
  @moduledoc """
  The other side of the practice chat (`MishkaAutomation.Channels.Practice`): its bots, its rooms and
  what was said in them, in the memory of this node, gone with it. It plays the server of a
  chat platform, and a person or a test plays the people:

      token = World.make_bot("Shop helper")
      World.say(token, room, person, "When do you open?")
      World.press(token, room, person, message_id, "c:9f3a:yes")

  An event is signed and posted to the address the bot was given, through the site's own endpoint
  in the process that says it, so it meets the same door as one from outside and needs no network.
  `World.again/2` sends its last event once more, as it was, with a wrong signature or with none.

  A bot plays the practice chat itself, or a real platform (`plays`,
  `MishkaAutomation.Channels.Practice.Telegram`, `MishkaAutomation.Channels.Practice.Slack`,
  `MishkaAutomation.Channels.Practice.Discord`): then its token, the shape of its events and their proof
  are that platform's, and so is what it shows of the site's answer to an event (`answered/3`, optional).

  How the next sends end is `World.answer_with/2`: `:ok`, `{:wait, seconds}` (a 429 with a time),
  `:down` (a 5xx), `:silent` (it takes the message and the answer never arrives), `:gone` (it
  knows no such room) or `:denied` (it does not know the token any more).

  Each change of a bot's chat is told on `topic/1` as `{:practice, token_hash}`.
  """

  use GenServer

  alias MishkaAutomation.Channels.Practice

  @most 200

  @typedoc "How a send ends."
  @type answers :: :ok | {:wait, pos_integer()} | :down | :silent | :gone | :denied

  @typedoc "A room of the practice chat."
  @type room :: %{id: String.t(), name: String.t(), kind: :direct | :group | :channel}

  @typedoc "A person in it."
  @type person :: %{id: String.t(), name: String.t()}

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  A new bot called `name`, made on the practice page of the site `site_id`, and its token. It plays
  the practice chat unless `plays` names another platform's stand-in.
  """
  @spec make_bot(String.t(), String.t() | nil, module()) :: String.t()
  def make_bot(name, site_id \\ nil, plays \\ Practice) do
    number = to_string(10_000_000 + :rand.uniform(89_999_999))
    token = plays.token(number)

    bot = %{
      id: number,
      name: plays.username(name, number),
      site_id: site_id,
      plays: plays,
      privacy?: true
    }

    :ok = GenServer.call(__MODULE__, {:make, token, bot})
    token
  end

  @doc "Whether a platform with a privacy mode keeps from the bot what a group says to nobody."
  @spec privacy(String.t(), boolean()) :: :ok
  def privacy(token, on?),
    do: GenServer.call(__MODULE__, {:change, token, %{privacy?: on?}})

  @doc "The bots the site `site_id` made here, `{token, bot}`, by their number."
  @spec bots(String.t()) :: [{String.t(), map()}]
  def bots(site_id), do: GenServer.call(__MODULE__, {:bots, site_id})

  @doc "Who `token` belongs to."
  @spec who(String.t()) :: {:ok, %{id: String.t(), name: String.t()}} | :error
  def who(token) do
    with {:ok, bot} <- bot(token), do: {:ok, %{id: bot.id, name: bot.name}}
  end

  @doc "The chat of the bot with `token`: its rooms and their messages, the oldest first."
  @spec bot(String.t()) :: {:ok, map()} | :error
  def bot(token), do: GenServer.call(__MODULE__, {:bot, token})

  @doc "Tells the practice chat where the bot listens, and the secret it signs with; nil ends it."
  @spec point(String.t(), String.t() | nil, String.t() | nil) :: :ok
  def point(token, address, secret),
    do: GenServer.call(__MODULE__, {:change, token, %{address: address, secret: secret}})

  @doc "Whether the practice chat is started on this node."
  @spec here?() :: boolean()
  def here?, do: is_pid(Process.whereis(__MODULE__))

  @doc "`plays` when `token` is a bot here that plays it, else nil: also where this world is not started."
  @spec played_by(String.t(), module()) :: module() | nil
  def played_by(token, plays) do
    with pid when is_pid(pid) <- Process.whereis(__MODULE__),
         {:ok, %{plays: ^plays}} <- bot(token) do
      plays
    else
      _not_of_this_chat -> nil
    end
  end

  @doc "What the platform a bot plays was told of it: its address, its secret, its scopes."
  @spec given(String.t(), map()) :: :ok
  def given(token, attrs), do: GenServer.call(__MODULE__, {:change, token, attrs})

  @doc "How the sends to this bot's rooms end from now on."
  @spec answer_with(String.t(), answers()) :: :ok
  def answer_with(token, answers),
    do: GenServer.call(__MODULE__, {:change, token, %{answers: answers}})

  @doc "A bot's message in a room, as its platform sends it."
  @spec send(String.t(), String.t(), map()) ::
          {:ok, String.t()}
          | {:wait, pos_integer()}
          | {:down | :uncertain | :refused | :denied, atom()}
  def send(token, room, payload), do: GenServer.call(__MODULE__, {:send, token, room, payload})

  @doc "Another text in the place of a bot's message."
  @spec edit(String.t(), String.t(), String.t(), map()) ::
          {:ok, String.t()}
          | {:wait, pos_integer()}
          | {:down | :uncertain | :refused | :denied, atom()}
  def edit(token, room, message_id, payload),
    do: GenServer.call(__MODULE__, {:edit, token, room, message_id, payload})

  @doc """
  `person` writes `text` in `room`. In a private chat it is for the bot; in a group it is when it is
  a command (`/ask when`), names the bot (`@Shop helper`) or answers one of its messages
  (`reply_to:`). Answers the event, and how the site answered.
  """
  @spec say(String.t(), room(), person(), String.t(), keyword()) ::
          {map(), pos_integer() | :nowhere | :told | :kept}
  def say(token, room, person, text, opts \\ []) do
    {:ok, bot} = bot(token)
    id = id()

    event =
      room
      |> event(person, id)
      |> Map.merge(meant(room, text, opts[:reply_to], bot))
      |> Map.merge(%{"message_id" => id, "reply_to" => opts[:reply_to], "said" => text})

    :ok = GenServer.call(__MODULE__, {:said, token, room, line(id, person, text, opts)})
    {event, deliver(token, event)}
  end

  defp meant(room, "/" <> command, _reply_to, _bot) when room.kind in [:direct, :group] do
    [name | rest] = String.split(command, " ", parts: 2)
    %{"kind" => "command", "command" => name, "text" => Enum.join(rest)}
  end

  defp meant(%{kind: :direct}, text, _reply_to, _bot), do: %{"kind" => "direct", "text" => text}

  defp meant(_group, text, reply_to, bot) do
    names? = String.contains?(text, "@" <> bot.name)
    unnamed = text |> String.replace("@" <> bot.name, "") |> String.trim()

    cond do
      is_binary(reply_to) ->
        %{"kind" => "reply", "text" => unnamed}

      names? ->
        %{"kind" => "mention", "text" => unnamed}

      true ->
        %{"kind" => "room", "text" => text}
    end
  end

  defp line(id, person, text, opts),
    do: %{id: id, from: person, text: text, buttons: [], reply_to: opts[:reply_to], only_for: nil}

  @doc "`person` presses the button `action` under the bot's message `message_id`."
  @spec press(String.t(), room(), person(), String.t(), String.t()) ::
          {map(), pos_integer() | :nowhere | :told | :kept}
  def press(token, room, person, message_id, action) do
    event =
      room
      |> event(person, id())
      |> Map.merge(%{
        "kind" => "press",
        "press" => %{"action" => action, "message_id" => message_id},
        "handle" => id()
      })

    {event, deliver(token, event)}
  end

  @doc """
  `person` sends the form that the last press opened (`form` of the bot, on a platform that has forms), with
  `text` in its field. Nothing when none is open.
  """
  @spec fill(String.t(), room(), person(), String.t()) ::
          {map(), pos_integer() | :nowhere | :kept} | :no_form
  def fill(token, room, person, text) do
    case bot(token) do
      {:ok, %{form: %{action: action, message_id: message_id}}} ->
        :ok = given(token, %{form: nil})

        event =
          room
          |> event(person, id())
          |> Map.merge(%{
            "kind" => "press",
            "press" => %{"action" => action, "message_id" => message_id, "words" => text},
            "handle" => id()
          })

        {event, deliver(token, event)}

      _none ->
        :no_form
    end
  end

  @doc "`person` gives the message `message_id` of `room` to the bot, with the command in its menu."
  @spec give(String.t(), room(), person(), String.t()) ::
          {map(), pos_integer() | :nowhere | :told | :kept}
  def give(token, room, person, message_id) do
    {:ok, bot} = bot(token)

    line =
      bot.rooms |> get_in([room.id, :lines]) |> List.wrap() |> Enum.find(&(&1.id == message_id))

    given = line && %{"id" => line.id, "from" => line.from.name, "text" => line.text}

    event = room |> event(person, id()) |> Map.merge(%{"kind" => "give", "given" => given})
    {event, deliver(token, event)}
  end

  @doc "A message of the bot that came with the site's answer to an event, not with a send."
  @spec shown(String.t(), String.t(), map()) :: :ok
  def shown(token, room, payload),
    do: GenServer.call(__MODULE__, {:shown, token, room, payload})

  @doc "The bot is added to `room` by `person`, or taken out of it (`kind`)."
  @spec move(String.t(), :added | :removed, room(), person()) ::
          {map(), pos_integer() | :nowhere | :told | :kept}
  def move(token, kind, room, person) do
    :ok = GenServer.call(__MODULE__, {kind, token, room})
    event = room |> event(person, id()) |> Map.put("kind", to_string(kind))
    {event, deliver(token, event)}
  end

  defp event(room, person, id) do
    %{
      "id" => id,
      "at" => System.system_time(:millisecond),
      "room" => %{"id" => room.id, "name" => room.name, "kind" => to_string(room.kind)},
      "from" => %{"id" => person.id, "name" => person.name}
    }
  end

  defp id,
    do: Integer.to_string(System.unique_integer([:positive, :monotonic]) + System.os_time())

  @doc """
  Posts `event` to the bot's address and answers the status, `:nowhere` when it has none, `:told` for one
  that went over a connection the site keeps, or `:kept` for an event its platform does not send it.
  `sign: :wrong` signs it with another secret and `sign: :none` not at all.
  """
  @spec deliver(String.t(), map(), keyword()) :: pos_integer() | :nowhere | :told | :kept
  def deliver(token, event, opts \\ []) do
    with {:ok, %{address: address, plays: plays} = bot} when is_binary(address) <- bot(token),
         :kept <- over_connection(plays, token, event, bot),
         body when is_binary(body) <- plays.body(event, bot) do
      :ok = GenServer.call(__MODULE__, {:change, token, %{last: event}})
      answer = request(address, body, plays.headers(body, bot.secret, opts[:sign]))
      if function_exported?(plays, :answered, 3), do: plays.answered(token, event, answer)
      answer.status
    else
      nil -> :kept
      :told -> GenServer.call(__MODULE__, {:change, token, %{last: event}}) && :told
      _no_address -> :nowhere
    end
  end

  defp over_connection(plays, token, event, bot) do
    if function_exported?(plays, :over_connection, 3),
      do: plays.over_connection(token, event, bot),
      else: :kept
  end

  @doc """
  Posts the last event of the bot once more, as a chat platform does when it is not sure that the
  first one arrived; `sign:` as in `deliver/3`. `:nowhere` when it has told none.
  """
  @spec again(String.t(), keyword()) :: pos_integer() | :nowhere | :told | :kept
  def again(token, opts \\ []) do
    case bot(token) do
      {:ok, %{last: %{} = event}} -> deliver(token, event, opts)
      _nothing_told -> :nowhere
    end
  end

  @doc "What the site answers to `body`, posted to its own `address` with no network."
  @spec request(String.t(), String.t(), %{String.t() => String.t()}) :: Req.Response.t()
  def request(address, body, headers) do
    Req.post!(address,
      body: body,
      headers: Map.put(headers, "host", URI.parse(address).host),
      plug: Application.fetch_env!(:mishka_cms_core, :endpoint),
      retry: false,
      redirect: false,
      decode_body: false
    )
  end

  @doc "Where the changes of the bot with `token` are told, with no part of the token in it."
  @spec topic(String.t()) :: String.t()
  def topic(token), do: "automation:practice:" <> hash(token)

  defp hash(token), do: :sha256 |> :crypto.hash(token) |> Base.encode16() |> String.slice(0, 16)

  @impl true
  def init(_none), do: {:ok, %{}}

  @impl true
  def handle_call({:make, token, bot}, _from, bots) do
    bot =
      Map.merge(bot, %{address: nil, secret: nil, answers: :ok, rooms: %{}, sent: 0, last: nil})

    {:reply, :ok, Map.put(bots, token, bot)}
  end

  def handle_call({:bots, site_id}, _from, bots) do
    mine = bots |> Enum.filter(fn {_token, bot} -> bot.site_id == site_id end)
    {:reply, Enum.sort_by(mine, fn {_token, bot} -> bot.id end), bots}
  end

  def handle_call({:bot, token}, _from, bots), do: {:reply, Map.fetch(bots, token), bots}

  def handle_call({:change, token, attrs}, _from, bots) when is_map_key(bots, token),
    do: {:reply, :ok, bots |> Map.update!(token, &Map.merge(&1, attrs)) |> changed(token)}

  def handle_call({:change, _unknown, _attrs}, _from, bots), do: {:reply, :ok, bots}

  def handle_call({kind, token, room}, _from, bots) when kind in [:added, :removed] do
    changed = Map.update!(bots, token, &%{&1 | rooms: moved(&1.rooms, kind, room)})
    {:reply, :ok, changed(changed, token)}
  end

  def handle_call({:said, token, room, line}, _from, bots),
    do: {:reply, :ok, bots |> Map.update!(token, &put_line(&1, room, line)) |> changed(token)}

  def handle_call({:shown, token, room_id, payload}, _from, bots) do
    case bots do
      %{^token => %{rooms: %{^room_id => room}} = bot} ->
        shown = put_line(bot, room, bot_line(id(), bot, payload))
        {:reply, :ok, bots |> Map.put(token, shown) |> changed(token)}

      _no_room ->
        {:reply, :ok, bots}
    end
  end

  def handle_call({:send, token, room_id, payload}, _from, bots) do
    case sends(bots[token], room_id) do
      {:ok, bot, room} ->
        id = id()
        line = bot_line(id, bot, payload)

        new_bots =
          bots
          |> Map.put(token, put_line(%{bot | sent: bot.sent + 1}, room, line))
          |> changed(token)

        {:reply, answered(bot.answers, id), new_bots}

      refused ->
        {:reply, refused, bots}
    end
  end

  def handle_call({:edit, token, room_id, message_id, payload}, _from, bots) do
    case sends(bots[token], room_id) do
      {:ok, bot, room} ->
        line = bot_line(message_id, bot, payload)
        lines = Enum.map(room.lines, &if(&1.id == message_id, do: line, else: &1))
        rooms = Map.put(bot.rooms, room_id, %{room | lines: lines})

        {:reply, answered(bot.answers, message_id),
         bots |> Map.put(token, %{bot | rooms: rooms}) |> changed(token)}

      refused ->
        {:reply, refused, bots}
    end
  end

  defp answered(:silent, _id), do: {:uncertain, :silent}
  defp answered(_ok, id), do: {:ok, id}

  defp sends(nil, _room), do: {:denied, :unknown_bot}
  defp sends(%{answers: :denied}, _room), do: {:denied, :unknown_bot}
  defp sends(%{answers: {:wait, seconds}}, _room), do: {:wait, seconds}
  defp sends(%{answers: :down}, _room), do: {:down, :down}
  defp sends(%{answers: :gone}, _room), do: {:refused, :no_room}

  defp sends(%{rooms: rooms} = bot, room_id) do
    case rooms do
      %{^room_id => room} -> {:ok, bot, room}
      _none -> {:refused, :no_room}
    end
  end

  defp bot_line(id, bot, payload),
    do: %{
      id: id,
      from: %{id: bot.id, name: bot.name, bot?: true},
      text: payload["text"],
      buttons: payload["buttons"] || [],
      reply_to: payload["reply_to"],
      only_for: payload["only_for"]
    }

  defp moved(rooms, :added, room), do: Map.put_new(rooms, room.id, Map.put(room, :lines, []))
  defp moved(rooms, :removed, room), do: Map.delete(rooms, room.id)

  defp put_line(bot, room, line) do
    rooms = moved(bot.rooms, :added, room)

    %{
      bot
      | rooms: Map.update!(rooms, room.id, &%{&1 | lines: Enum.take(&1.lines ++ [line], -@most)})
    }
  end

  defp changed(bots, token) do
    Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic(token), {:practice, hash(token)})
    bots
  end
end
