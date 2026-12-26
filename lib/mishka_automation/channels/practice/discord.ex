# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.Discord do
  @moduledoc """
  The practice chat playing Discord (#50): an application is made here (`make_app/2`), as in the
  Developer Portal, with an id, a key pair and the token of its bot. Its people's commands and presses
  arrive as Discord's interactions, signed with its key, and its token is answered here in place of the
  HTTP API. `MishkaAutomation.Channels.Discord` runs as it is, and knows only that its request was
  answered.

  It is written from Discord's documentation, not from recorded answers, and keeps Discord's own rules:

    * an address is saved only when it answers a real test and refuses one with a wrong signature
      (`save_address/2`);
    * only a command the application registered is sent, and never what a channel says;
    * what the site answers at once is shown (`answered/3`), and an interaction is answered to its person
      alone by its token.

  The world of the practice chat is not started in a production build, so there no token is ever
  answered here.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Bitwise

  alias MishkaAutomation.Channels.Discord.{Commands, Interaction}
  alias MishkaAutomation.Channels.Practice.{Cast, World}
  alias MishkaAutomation.Channels.Practice.Discord.Gateway

  @json "application/json"
  @guild "9000000000000000001"
  @roles [
    %{id: "9000000000000000071", name: "Editors"},
    %{id: "9000000000000000072", name: "Moderators"}
  ]
  @have %{"41" => ["9000000000000000072"], "42" => ["9000000000000000071"]}
  @epoch_ms 1_420_070_400_000
  @ids "12000000000"
  @tones %{3 => "yes", 4 => "no"}
  @only_theirs 64

  ## The application, as the Developer Portal makes it

  @doc "A token as Discord gives a bot, for the one with `number`."
  @spec token(String.t()) :: String.t()
  def token(number) do
    [number |> application() |> Base.url_encode64(padding: false), random(4), random(28)]
    |> Enum.join(".")
  end

  defp random(bytes),
    do: bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  # Discord's ids have about 19 digits.
  defp application(number), do: @ids <> number

  @doc "The name of a bot, as it was given."
  @spec username(String.t(), String.t()) :: String.t()
  def username(name, _number), do: name

  @doc "Makes the application `name` on the practice page of the site `site_id`, and answers its bot token."
  @spec make_app(String.t(), String.t()) :: String.t()
  def make_app(name, site_id) do
    token = World.make_bot(name, site_id, __MODULE__)
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    key = Base.encode16(public, case: :lower)

    :ok =
      World.given(token, %{
        secret: private,
        public_key: key,
        tested?: false,
        commands: [],
        roles: @roles
      })

    token
  end

  @doc "The roles the person `id` of the practice chat has on the server of `bot`: one that was deleted there is of nobody."
  @spec roles(map(), String.t()) :: [%{id: String.t(), name: String.t()}]
  def roles(bot, id), do: Enum.filter(bot.roles, &(&1.id in Map.get(@have, id, [])))

  @doc "What a person copies from the portal: the id, the public key and the token."
  @spec keys(String.t()) :: %{String.t() => String.t()}
  def keys(token) do
    {:ok, bot} = World.bot(token)
    %{"application" => application(bot.id), "public_key" => bot.public_key, "token" => token}
  end

  @doc """
  Saves `address` as the one Discord calls, once it answered a real test and refused one with a wrong
  signature, as Discord does.
  """
  @spec save_address(String.t(), String.t()) :: :ok | {:error, String.t()}
  def save_address(token, address) do
    with {:ok, bot} <- World.bot(token),
         "http" <> _rest = address <- String.trim(address),
         body = JSON.encode!(%{"type" => 1, "application_id" => application(bot.id)}),
         %{status: 200, body: pong} <-
           World.request(address, body, headers(body, bot.secret, nil)),
         {:ok, %{"type" => 1}} <- JSON.decode(pong),
         %{status: 401} <- World.request(address, body, headers(body, bot.secret, :wrong)) do
      World.given(token, %{address: address, tested?: true})
    else
      _not_answered ->
        {:error,
         gettext(
           "This address did not pass the test, so Discord does not save it. Paste the three values on the connect page first."
         )}
    end
  end

  ## What a person does, as Discord tells it

  @doc "The headers of a request, signed with the application's own key, with a wrong one or not at all."
  @spec headers(String.t(), binary() | nil, atom() | nil) :: %{String.t() => String.t()}
  def headers(_body, _key, :none), do: %{"content-type" => @json}

  def headers(body, _key, :wrong) do
    {_public, another} = :crypto.generate_key(:eddsa, :ed25519)
    signed(body, another, DateTime.utc_now())
  end

  def headers(body, key, _right), do: signed(body, key, DateTime.utc_now())

  @doc "The headers Discord sends with `body`, signed with the private `key` at the time `at`."
  @spec signed(String.t(), binary(), DateTime.t()) :: %{String.t() => String.t()}
  def signed(body, key, at) do
    time = at |> DateTime.to_unix() |> to_string()
    signature = :crypto.sign(:eddsa, :none, [time, body], [key, :ed25519])

    %{
      "content-type" => @json,
      "x-signature-timestamp" => time,
      "x-signature-ed25519" => Base.encode16(signature, case: :lower)
    }
  end

  @doc "The body Discord sends for `event`, or nil for one it does not send to this application."
  @spec body(map(), map()) :: String.t() | nil
  def body(event, bot) do
    case told(event, Enum.map(bot.commands, & &1["name"])) do
      nil ->
        nil

      told ->
        event
        |> around(bot)
        |> Map.merge(told)
        |> JSON.encode!()
    end
  end

  # The form of a press, sent: its field stands in a label.
  defp told(%{"kind" => "press", "press" => %{"words" => words} = press}, _commands) do
    field = %{"type" => 4, "custom_id" => "words", "value" => words}

    %{
      "type" => 5,
      "data" => %{
        "custom_id" => press["action"],
        "components" => [%{"type" => 18, "component" => field}]
      },
      "message" => %{"id" => outside(press["message_id"])}
    }
  end

  defp told(%{"kind" => "press", "press" => press}, _commands),
    do: %{
      "type" => 3,
      "data" => %{"component_type" => 2, "custom_id" => press["action"]},
      "message" => %{"id" => outside(press["message_id"])}
    }

  defp told(%{"kind" => "give", "given" => %{} = given}, commands) do
    id = outside(given["id"])

    message = %{
      "id" => id,
      "content" => given["text"],
      "author" => %{"username" => given["from"]}
    }

    data = %{
      "type" => Commands.on_a_message(),
      "name" => Commands.give(),
      "target_id" => id,
      "resolved" => %{"messages" => %{id => message}}
    }

    if Commands.give() in commands, do: %{"type" => 2, "data" => data}
  end

  defp told(%{"kind" => "command", "command" => name, "text" => text}, commands) do
    option = %{"type" => 3, "name" => "text", "value" => text}

    cond do
      name not in commands ->
        nil

      name in Commands.bare() or (name == Commands.cards() and text == "") ->
        %{"type" => 2, "data" => %{"type" => 1, "name" => name}}

      text != "" ->
        %{"type" => 2, "data" => %{"type" => 1, "name" => name, "options" => [option]}}

      true ->
        nil
    end
  end

  defp told(_not_sent, _commands), do: nil

  defp around(%{"from" => from, "room" => room} = event, bot) do
    member = person(from, bot)
    channel = %{"id" => channel(room["id"]), "type" => 0, "name" => slug(room["name"])}

    %{
      "id" => outside(event["id"]),
      "application_id" => application(bot.id),
      "token" => handle(bot, event),
      "version" => 1
    }
    |> Map.merge(
      if room["kind"] == "direct",
        do: %{"user" => member["user"], "channel" => %{"id" => channel["id"], "type" => 1}},
        else: %{
          "member" => member,
          "guild_id" => @guild,
          "channel" => channel,
          "app_permissions" => to_string(Interaction.permissions())
        }
    )
  end

  @doc """
  Tells `event` over the connection the site keeps (`MishkaAutomation.Channels.Practice.Discord.Gateway`), as
  Discord tells every message of a channel the bot is in: `:told`, or `:kept` for what Discord tells
  otherwise, and while no connection is there.
  """
  @spec over_connection(String.t(), map(), map()) :: :told | :kept
  def over_connection(token, %{"kind" => kind} = event, bot)
      when kind in ~w(direct mention reply room) do
    case Gateway.tell(token, "MESSAGE_CREATE", message(event, bot)) do
      0 -> :kept
      _sessions -> :told
    end
  end

  def over_connection(_token, _event, _bot), do: :kept

  # Discord writes the text of a message for the bots it is for, and leaves it empty for the others.
  defp message(event, bot) do
    %{"user" => user} = who = person(event["from"], bot)
    me = Gateway.me(bot.id)
    named = "@" <> bot.name

    to_it? =
      event["kind"] == "direct" or String.contains?(event["said"], named) or answers?(event, bot)

    %{
      "id" => outside(event["message_id"]),
      "type" => 0,
      "author" => user,
      "channel_id" => channel(event["room"]["id"]),
      "content" => if(to_it?, do: String.replace(event["said"], named, "<@#{me}>"), else: ""),
      "mentions" =>
        if(to_it?, do: [%{"id" => me, "username" => bot.name, "bot" => true}], else: [])
    }
    |> Map.merge(
      if event["room"]["kind"] == "direct",
        do: %{"channel_type" => 1, "mentions" => []},
        else: %{
          "channel_type" => 0,
          "guild_id" => @guild,
          "member" => Map.delete(who, "user")
        }
    )
    |> answering(event["reply_to"], bot)
  end

  # Whoever answers a message calls its writer, unless they say not to.
  defp answers?(event, bot), do: match?(%{from: %{bot?: true}}, line(event["reply_to"], bot))

  defp line(id, bot),
    do: bot.rooms |> Map.values() |> Enum.flat_map(& &1.lines) |> Enum.find(&(&1.id == id))

  defp answering(message, nil, _bot), do: message

  defp answering(message, id, bot) do
    writer = if match?(%{from: %{bot?: true}}, line(id, bot)), do: Gateway.me(bot.id), else: "0"

    Map.merge(message, %{
      "message_reference" => %{"message_id" => outside(id)},
      "referenced_message" => %{"id" => outside(id), "author" => %{"id" => writer}}
    })
  end

  defp person(from, bot) do
    %{
      "user" => %{"id" => from["id"], "username" => from["name"], "global_name" => from["name"]},
      "roles" => bot |> roles(from["id"]) |> Enum.map(& &1.id)
    }
  end

  # An id of Discord's holds the millisecond it was made in, and one of the practice chat the nanosecond.
  defp outside(id) do
    ns = String.to_integer(id)
    to_string(bsl(div(ns, 1_000_000) - @epoch_ms, 22) + rem(ns, 1_000_000))
  end

  defp inside(nil), do: nil

  defp inside(id) do
    number = String.to_integer(id)
    to_string((bsr(number, 22) + @epoch_ms) * 1_000_000 + band(number, bsl(1, 22) - 1))
  end

  # Whoever holds the token of an interaction may answer it, so it names its bot, its room and its person.
  defp handle(bot, event) do
    [bot.site_id, bot.id, event["room"]["id"], event["from"]["id"]]
    |> JSON.encode!()
    |> Base.url_encode64(padding: false)
  end

  defp channel("g" <> id), do: "1" <> id
  defp channel("p" <> id), do: "2" <> id

  defp room("1" <> id), do: "g" <> id
  defp room("2" <> id), do: "p" <> id
  defp room(another), do: another

  defp slug(name), do: name |> String.downcase() |> String.replace(" ", "-")

  @doc "Shows what the site answered an event with, as Discord shows it: a message, a form, or nothing yet."
  @spec answered(String.t(), map(), Req.Response.t()) :: :ok
  def answered(token, event, %{status: 200, body: body}) do
    case JSON.decode(body) do
      {:ok, %{"type" => 4, "data" => data}} ->
        World.shown(token, event["room"]["id"], payload(data, event["from"]["id"]))

      {:ok, %{"type" => 9, "data" => %{"components" => [field]} = form}} ->
        opened = %{
          title: form["title"],
          label: field["label"],
          action: form["custom_id"],
          message_id: event["press"]["message_id"]
        }

        World.given(token, %{form: opened})

      _shown_later ->
        :ok
    end
  end

  def answered(_token, _event, _refused), do: :ok

  ## What the site asks of Discord

  @doc """
  This module, an adapter of `Req` that answers in Discord's place, when `token` is an application of the
  practice chat that plays Discord; nil for any other. One that was made before this node started is answered as a
  token Discord does not know, so a kept account of the practice chat never reaches the real one.
  """
  @spec stand_in(String.t()) :: module() | nil
  def stand_in(token),
    do:
      World.played_by(token, __MODULE__) ||
        if(World.here?() and made_here?(token), do: __MODULE__)

  # The ids of the practice chat lie within a quarter of one second of Discord's own time.
  defp made_here?(token) do
    case token |> String.split(".") |> hd() |> Base.url_decode64(padding: false) do
      {:ok, @ids <> number} -> number =~ ~r/\A\d{8}\z/
      _another -> false
    end
  end

  @doc "Answers `request` of an application, whose token is in its header, or of one interaction."
  @spec run(Req.Request.t()) :: {Req.Request.t(), Req.Response.t() | Exception.t()}
  def run(request) do
    "/api/v10/" <> path = request.url.path

    params =
      if request.body in [nil, ""],
        do: nil,
        else: request.body |> IO.iodata_to_binary() |> JSON.decode!()

    answer =
      case Req.Request.get_header(request, "authorization") do
        ["Bot " <> token] -> asked(request.method, String.split(path, "/"), params, token)
        [] -> by_interaction(request.method, String.split(path, "/"), params)
      end

    case answer do
      :silent ->
        {request, Req.TransportError.exception(reason: :timeout)}

      {status, body} ->
        headers = [{"content-type", @json}]
        {request, Req.Response.new(status: status, headers: headers, body: JSON.encode!(body))}
    end
  end

  defp asked(verb, path, params, token) do
    case World.bot(token) do
      {:ok, %{answers: how} = bot} when how != :denied ->
        asked(verb, path, params, token, bot)

      _not_known ->
        refused(401, 0)
    end
  end

  defp asked(:get, ["applications", "@me"], _params, _token, bot),
    do:
      {200,
       %{
         "id" => application(bot.id),
         "name" => bot.name,
         "verify_key" => bot.public_key,
         "flags" => 0
       }}

  defp asked(:get, ["gateway", "bot"], _params, token, _bot), do: {200, Gateway.told(token)}

  defp asked(:put, ["applications", _id, "commands"], commands, token, _bot) do
    :ok = World.given(token, %{commands: commands})
    {200, commands}
  end

  defp asked(:get, ["users", "@me", "guilds"], _params, _token, _bot),
    do: {200, [%{"id" => @guild, "name" => "Practice server"}]}

  defp asked(:get, ["guilds", @guild, "roles"], _params, _token, bot) do
    everybody = %{"id" => @guild, "name" => "@everyone"}

    its_own = %{
      "id" => "9000000000000000079",
      "name" => bot.name,
      "tags" => %{"bot_id" => bot.id}
    }

    {200, [everybody, its_own | Enum.map(bot.roles, &%{"id" => &1.id, "name" => &1.name})]}
  end

  defp asked(:get, ["channels", id], _params, _token, bot) do
    case bot.rooms[room(id)] || Enum.find(Cast.rooms(), &(&1.id == room(id))) do
      nil -> refused(404, 10_003)
      %{name: name} -> {200, %{"id" => id, "name" => slug(name)}}
    end
  end

  defp asked(:post, ["channels", id, "messages"], params, token, _bot),
    do: token |> World.send(room(id), payload(params, nil)) |> sent()

  defp asked(:patch, ["channels", id, "messages", message], params, token, _bot),
    do: token |> World.edit(room(id), inside(message), payload(params, nil)) |> sent()

  defp asked(_verb, _path, _params, _token, _bot), do: refused(404, 0)

  # What is put in the place of the first answer is seen by whoever saw that one: its person alone.
  defp by_interaction(:patch, [_webhooks, id, handle, "messages", "@original"], params),
    do: by_interaction(:post, ["webhooks", id, handle], Map.delete(params, "flags"))

  defp by_interaction(:post, ["webhooks", _application, handle], params) do
    with {:ok, json} <- Base.url_decode64(handle, padding: false),
         {:ok, [site_id, number, room, person]} <- JSON.decode(json),
         {token, _bot} <- Cast.bot(site_id, number) do
      token |> World.send(room, payload(params, person)) |> sent()
    else
      _unknown -> refused(404, 10_015)
    end
  end

  defp refused(status, code), do: {status, %{"code" => code, "message" => "Refused"}}

  defp sent({:ok, id}), do: {200, %{"id" => outside(id)}}
  defp sent({:uncertain, _why}), do: :silent
  defp sent({:down, _why}), do: {503, %{}}
  defp sent({:denied, _why}), do: refused(401, 0)
  defp sent({:refused, _why}), do: refused(404, 10_003)
  defp sent({:wait, seconds}), do: {429, %{"retry_after" => seconds, "global" => false}}

  # The words a reader of Discord sees, and the buttons as the practice page draws them.
  defp payload(params, person) do
    %{
      "text" => shown(params["content"]),
      "buttons" =>
        for(
          %{"components" => buttons} <- params["components"] || [],
          button <- buttons,
          do: %{
            "label" => button["label"],
            "action" => button["custom_id"],
            "url" => button["url"],
            "tone" => Map.get(@tones, button["style"], "plain")
          }
        ),
      "reply_to" => inside(get_in(params, ["message_reference", "message_id"])),
      "only_for" => person && alone(params, person)
    }
  end

  # What is said at once is for everybody unless it says otherwise.
  defp alone(%{"flags" => flags}, _person) when band(flags, @only_theirs) == 0, do: nil
  defp alone(_params, person), do: person

  defp shown(text) do
    ~r/(?<!\\)\[((?:[^\[\]\\]|\\.)*)\]\((https:[^()\s]*)\)/
    |> Regex.replace(text, "\\1")
    |> String.replace(~r/\\([\\*_~`|\[\]<>#-])/, "\\1")
  end
end
