# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.Slack do
  @moduledoc """
  The practice chat playing Slack (#49): an app is made here from the manifest the site wrote
  (`make_app/2`), as in Slack's own settings, and has a bot token and a signing secret to copy. Its
  people's messages arrive as Slack's events, signed as Slack signs them, and its token is answered here
  in place of the Web API. `MishkaAutomation.Channels.Slack` runs as it is, and knows only that its
  request was answered.

  It is written from Slack's documentation, not from recorded answers, and keeps Slack's own rules: a
  channel sends the app a mention and nothing else, a text that begins with a slash is never sent,
  since Slack takes it for a command of its own, and the test of the address needs the site to know the
  signing secret.

  The world of the practice chat is not started in a production build, so there no token is ever
  answered here.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Practice.{Cast, World}

  @team %{"id" => "T0PRACTICE", "name" => "Practice workspace"}
  @json "application/json"
  @form "application/x-www-form-urlencoded"
  @tones %{"primary" => "yes", "danger" => "no"}

  ## The app, as Slack's settings make it

  @doc "A token as Slack gives a bot, for the one with `number`."
  @spec token(String.t()) :: String.t()
  def token(number), do: Enum.join(["xoxb", number, random(12)], "-")

  @doc "The user name a bot called `name` gets."
  @spec username(String.t(), String.t()) :: String.t()
  def username(name, _number),
    do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "_")

  defp random(bytes), do: bytes |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)

  @doc """
  Makes the app that `manifest`, the text of a manifest, describes, on the practice page of the site
  `site_id`, and answers its bot token. Its address is known from then on, and not tested yet.
  """
  @spec make_app(String.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def make_app(manifest, site_id) do
    case JSON.decode(manifest) do
      {:ok,
       %{
         "features" => %{"bot_user" => %{"display_name" => name}},
         "oauth_config" => %{"scopes" => %{"bot" => scopes}},
         "settings" => %{
           "event_subscriptions" => %{"request_url" => address},
           "interactivity" => %{"is_enabled" => true, "request_url" => address}
         }
       }} ->
        token = World.make_bot(name, site_id, __MODULE__)

        :ok =
          World.given(token, %{
            address: address,
            secret: random(16),
            scopes: scopes,
            tested?: false
          })

        {:ok, token}

      _no_manifest ->
        {:error,
         gettext("This is not the manifest of an app. Copy all of it from the first step.")}
    end
  end

  @doc "What a person copies from the settings of the app: its token and its signing secret."
  @spec keys(String.t()) :: %{String.t() => String.t()}
  def keys(token) do
    {:ok, bot} = World.bot(token)
    %{"token" => token, "signing" => bot.secret}
  end

  @doc """
  Slack's test of the address: one signed request with a random text, which has to come back. Answers
  the status, or `:wrong` when something else came back.
  """
  @spec test_address(String.t()) :: pos_integer() | :wrong
  def test_address(token) do
    {:ok, bot} = World.bot(token)
    challenge = random(16)
    body = JSON.encode!(%{"type" => "url_verification", "challenge" => challenge})

    case World.request(bot.address, body, headers(body, bot.secret, nil)) do
      %{status: 200, body: ^challenge} ->
        :ok = World.given(token, %{tested?: true})
        200

      %{status: 200} ->
        :wrong

      %{status: status} ->
        status
    end
  end

  ## What a person does, as Slack tells it

  @doc "The headers of a request, signed with the app's own secret, with a wrong one or not at all."
  @spec headers(String.t(), String.t() | nil, atom() | nil) :: %{String.t() => String.t()}
  def headers(body, _secret, :none), do: %{"content-type" => type(body)}
  def headers(body, _secret, :wrong), do: signed(body, "another", DateTime.utc_now())
  def headers(body, secret, _right), do: signed(body, secret || "", DateTime.utc_now())

  @doc "The headers Slack sends with `body`, signed with `secret` at the time `at`."
  @spec signed(String.t(), String.t(), DateTime.t()) :: %{String.t() => String.t()}
  def signed(body, secret, at) do
    time = at |> DateTime.to_unix() |> to_string()
    mac = :crypto.mac(:hmac, :sha256, secret, ["v0:", time, ":", body])

    %{
      "content-type" => type(body),
      "x-slack-request-timestamp" => time,
      "x-slack-signature" => "v0=" <> Base.encode16(mac, case: :lower)
    }
  end

  defp type("payload=" <> _rest), do: @form
  defp type(_json), do: @json

  @doc "The body Slack sends for `event`, or nil for one it does not send to this app."
  @spec body(map(), map()) :: String.t() | nil
  def body(%{"kind" => "press", "press" => press} = event, bot) do
    payload = %{
      "type" => "block_actions",
      "team" => @team,
      "user" => %{"id" => user(event["from"]["id"]), "team_id" => @team["id"]},
      "container" => %{
        "type" => "message",
        "message_ts" => ts(press["message_id"]),
        "channel_id" => channel(event["room"]["id"])
      },
      "channel" => %{"id" => channel(event["room"]["id"]), "name" => name(event["room"])},
      "actions" => [
        %{
          "type" => "button",
          "action_id" => "b0",
          "value" => press["action"],
          "action_ts" => ts(event["id"])
        }
      ],
      "api_app_id" => "A" <> bot.id
    }

    "payload=" <> URI.encode_www_form(JSON.encode!(payload))
  end

  def body(event, bot) do
    case told(event, bot) do
      nil ->
        nil

      told ->
        JSON.encode!(%{
          "type" => "event_callback",
          "team_id" => @team["id"],
          "api_app_id" => "A" <> bot.id,
          "event_id" => "Ev" <> event["id"],
          "event_time" => div(event["at"], 1_000),
          "authorizations" => [
            %{"team_id" => @team["id"], "user_id" => itself(bot), "is_bot" => true}
          ],
          "event" => told
        })
    end
  end

  defp told(%{"kind" => "added"} = event, bot),
    do: %{
      "type" => "member_joined_channel",
      "user" => itself(bot),
      "channel" => channel(event["room"]["id"]),
      "channel_type" => "C",
      "inviter" => user(event["from"]["id"])
    }

  defp told(%{"kind" => "removed"} = event, _bot),
    do: %{"type" => "channel_left", "channel" => channel(event["room"]["id"])}

  # Slack answers a slash itself: it has no such command.
  defp told(%{"said" => "/" <> _command}, _bot), do: nil

  defp told(%{"said" => said, "room" => %{"kind" => "direct"}} = event, bot),
    do: event |> message(bot, said) |> Map.merge(%{"type" => "message", "channel_type" => "im"})

  defp told(%{"said" => said} = event, bot) do
    named = "@" <> bot.name

    if String.contains?(said, named),
      do: event |> message(bot, said, named) |> Map.put("type", "app_mention")
  end

  defp message(event, bot, said, named \\ nil) do
    text = safe(said)

    %{
      "user" => user(event["from"]["id"]),
      "channel" => channel(event["room"]["id"]),
      "ts" => ts(event["message_id"]),
      "text" => if(named, do: String.replace(text, named, "<@" <> itself(bot) <> ">"), else: text)
    }
    |> in_thread(event["reply_to"] && root(bot, event))
  end

  # A thread is named by the message it began with.
  defp root(%{rooms: rooms}, %{"reply_to" => id, "room" => %{"id" => room}}) do
    line = rooms |> get_in([room, :lines]) |> List.wrap() |> Enum.find(&(&1.id == id))
    (line && line.reply_to) || id
  end

  defp in_thread(message, nil), do: message
  defp in_thread(message, id), do: Map.put(message, "thread_ts", ts(id))

  defp safe(text),
    do:
      text
      |> String.replace("&", "&amp;")
      |> String.replace("<", "&lt;")
      |> String.replace(">", "&gt;")

  # The ids of Slack: a channel, a direct message, a person, and the time that names a message.
  defp channel("g" <> id), do: "C" <> id
  defp channel("p" <> id), do: "D" <> id

  defp room("C" <> id), do: "g" <> id
  defp room("D" <> id), do: "p" <> id
  defp room(another), do: another

  defp user(id), do: "U" <> id
  defp itself(bot), do: "UB" <> bot.id
  defp person("U" <> id), do: id
  defp person(_nobody), do: nil

  defp ts(id) do
    {seconds, rest} = String.split_at(id, 10)
    seconds <> "." <> rest
  end

  defp id(nil), do: nil
  defp id(ts), do: String.replace(ts, ".", "")

  defp name(%{"kind" => "direct"}), do: "directmessage"
  defp name(%{"name" => name}), do: slug(name)
  defp slug(name), do: name |> String.downcase() |> String.replace(" ", "-")

  ## What the site asks of Slack

  @doc """
  This module, an adapter of `Req` that answers in Slack's place, when `token` is an app of the practice
  chat that plays Slack; nil for any other.
  """
  @spec stand_in(String.t()) :: module() | nil
  def stand_in(token), do: World.played_by(token, __MODULE__)

  @doc "Answers `request` of an app, whose token is in its header."
  @spec run(Req.Request.t()) :: {Req.Request.t(), Req.Response.t() | Exception.t()}
  def run(request) do
    "/api/" <> method = request.url.path
    ["Bearer " <> token] = Req.Request.get_header(request, "authorization")
    {:ok, bot} = World.bot(token)

    case asked(method, params(request), bot, token) do
      :silent ->
        {request, Req.TransportError.exception(reason: :timeout)}

      {status, headers, body} ->
        {request, Req.Response.new(status: status, headers: headers, body: JSON.encode!(body))}
    end
  end

  defp params(request) do
    body = IO.iodata_to_binary(request.body)

    case Req.Request.get_header(request, "content-type") do
      [@json <> _charset] -> JSON.decode!(body)
      _form -> URI.decode_query(body)
    end
  end

  defp asked(_method, _params, %{answers: :denied}, _token), do: refused("invalid_auth")

  defp asked("auth.test", _params, bot, _token),
    do:
      done(
        %{
          "team" => @team["name"],
          "team_id" => @team["id"],
          "user" => bot.name,
          "user_id" => itself(bot),
          "bot_id" => "B" <> bot.id
        },
        [{"x-oauth-scopes", Enum.join(bot.scopes, ",")}]
      )

  defp asked("users.info", %{"user" => id}, _bot, _token) do
    case Enum.find(Cast.people(), &(&1.id == person(id))) do
      nil ->
        refused("user_not_found")

      %{name: name} ->
        done(%{
          "user" => %{"id" => id, "profile" => %{"display_name" => ""}, "real_name" => name}
        })
    end
  end

  defp asked("conversations.info", %{"channel" => id}, bot, _token) do
    case bot.rooms[room(id)] || Enum.find(Cast.rooms(), &(&1.id == room(id))) do
      nil -> refused("channel_not_found")
      %{name: name} -> done(%{"channel" => %{"id" => id, "name" => slug(name)}})
    end
  end

  defp asked("chat.update", %{"channel" => channel, "ts" => ts} = params, _bot, token),
    do: token |> World.edit(room(channel), id(ts), payload(params)) |> sent("ts")

  defp asked("chat.postMessage", %{"channel" => channel} = params, _bot, token),
    do: token |> World.send(room(channel), payload(params)) |> sent("ts")

  defp asked("chat.postEphemeral", %{"channel" => channel} = params, _bot, token),
    do: token |> World.send(room(channel), payload(params)) |> sent("message_ts")

  defp asked(_method, _params, _bot, _token), do: refused("unknown_method")

  defp done(result, headers \\ []),
    do: {200, [{"content-type", @json} | headers], Map.put(result, "ok", true)}

  defp refused(why), do: {200, [{"content-type", @json}], %{"ok" => false, "error" => why}}

  defp sent({:ok, id}, name), do: done(%{name => ts(id)})
  defp sent({:uncertain, _why}, _name), do: :silent
  defp sent({:down, _why}, _name), do: {503, [{"content-type", "text/html"}], ""}
  defp sent({:denied, _why}, _name), do: refused("invalid_auth")
  defp sent({:refused, _why}, _name), do: refused("channel_not_found")

  defp sent({:wait, seconds}, _name),
    do:
      {429, [{"content-type", @json}, {"retry-after", to_string(seconds)}],
       %{"ok" => false, "error" => "ratelimited"}}

  # The words a reader of Slack sees, and the buttons as the practice page draws them.
  defp payload(params) do
    %{
      "text" => shown(params["text"]),
      "buttons" =>
        for(
          %{"type" => "actions", "elements" => buttons} <- params["blocks"] || [],
          button <- buttons,
          do: %{
            "label" => button["text"]["text"],
            "action" => button["value"],
            "url" => button["url"],
            "tone" => Map.get(@tones, button["style"], "plain")
          }
        ),
      "reply_to" => id(params["thread_ts"]),
      "only_for" => person(params["user"])
    }
  end

  defp shown(text) do
    ~r/<([^<>|]+)\|([^<>]*)>/
    |> Regex.replace(text, "\\2")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
  end
end
