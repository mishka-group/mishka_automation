# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.Telegram do
  @moduledoc """
  The practice chat playing Telegram (#47): a bot made as one of Telegram's
  (`MishkaAutomation.Channels.Practice.World.make_bot/3`) has a token like BotFather's, its people's
  messages arrive as Telegram's updates with its header, and its token is answered here in place of
  the Bot API. `MishkaAutomation.Channels.Telegram` runs as it is, and knows only that its request was
  answered.

  It is written from the documentation of the Bot API, not from recorded answers. The bot's privacy
  mode is on until the person turns it off, and then Telegram's own rule holds: a message of a group
  that is not meant for the bot is not sent to the site at all.

  The world of the practice chat is not started in a production build, so there no token is ever
  answered here.
  """

  alias MishkaAutomation.Channels.Practice.World

  @header "x-telegram-bot-api-secret-token"
  @quiet ~w(mention room)
  @tones %{"success" => "yes", "danger" => "no"}

  ## What a person does, as Telegram tells it

  @doc "A token as BotFather gives one, for the bot with `number`."
  @spec token(String.t()) :: String.t()
  def token(number) do
    code = 25 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    number <> ":AA" <> code
  end

  @doc "The user name a bot called `name` gets, which ends with `bot` as Telegram asks."
  @spec username(String.t(), String.t()) :: String.t()
  def username(name, number) do
    word = name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "_")
    "#{word}_#{String.slice(number, 0, 4)}_bot"
  end

  @doc "The headers of an update, with the bot's own secret, a wrong one or none."
  @spec headers(String.t(), String.t() | nil, atom() | nil) :: %{String.t() => String.t()}
  def headers(_body, _secret, :none), do: %{"content-type" => "application/json"}

  def headers(_body, _secret, :wrong),
    do: %{"content-type" => "application/json", @header => "another"}

  def headers(_body, secret, _right),
    do: %{"content-type" => "application/json", @header => secret}

  @doc "The body Telegram sends for `event`, or nil for one it does not send to this bot."
  @spec body(map(), map()) :: String.t() | nil
  def body(%{"kind" => kind}, %{privacy?: true}) when kind in @quiet, do: nil

  def body(event, bot),
    do: event |> update(bot) |> Map.put("update_id", number(event["id"])) |> JSON.encode!()

  defp update(%{"kind" => "press", "press" => press} = event, bot) do
    %{
      "callback_query" => %{
        "id" => event["handle"],
        "from" => person(event["from"]),
        "data" => press["action"],
        "message" => %{
          "message_id" => number(press["message_id"]),
          "chat" => chat(event["room"]),
          "date" => seconds(event),
          "from" => itself(bot)
        }
      }
    }
  end

  defp update(%{"kind" => kind} = event, bot) when kind in ~w(added removed) do
    {before, now} = if kind == "added", do: {"left", "member"}, else: {"member", "left"}

    %{
      "my_chat_member" => %{
        "chat" => chat(event["room"]),
        "from" => person(event["from"]),
        "date" => seconds(event),
        "old_chat_member" => %{"user" => itself(bot), "status" => before},
        "new_chat_member" => %{"user" => itself(bot), "status" => now}
      }
    }
  end

  defp update(%{"said" => said} = event, bot) do
    message = %{
      "message_id" => number(event["message_id"]),
      "from" => person(event["from"]),
      "chat" => chat(event["room"]),
      "date" => seconds(event),
      "text" => said,
      "entities" => entities(said, "@" <> bot.name)
    }

    %{"message" => answered(message, event["reply_to"], bot)}
  end

  defp answered(message, nil, _bot), do: message

  defp answered(message, id, bot),
    do:
      Map.put(message, "reply_to_message", %{
        "message_id" => number(id),
        "from" => itself(bot),
        "chat" => message["chat"]
      })

  defp entities("/" <> _command = said, _name) do
    [command | _words] = String.split(said, [" ", "\n"], parts: 2)
    [%{"type" => "bot_command", "offset" => 0, "length" => units(command)}]
  end

  defp entities(said, name) do
    case String.split(said, name, parts: 2) do
      [before, _after] ->
        [%{"type" => "mention", "offset" => units(before), "length" => units(name)}]

      [_whole] ->
        []
    end
  end

  defp units(text),
    do: text |> :unicode.characters_to_binary(:utf8, {:utf16, :big}) |> byte_size() |> div(2)

  defp seconds(%{"at" => at}), do: div(at, 1_000)

  defp person(%{"id" => id, "name" => name}) do
    [first | last] = String.split(name, " ", parts: 2)

    %{
      "id" => number(id),
      "is_bot" => false,
      "first_name" => first,
      "last_name" => Enum.join(last)
    }
  end

  defp itself(bot),
    do: %{
      "id" => number(bot.id),
      "is_bot" => true,
      "first_name" => bot.name,
      "username" => bot.name
    }

  # A group's id is below zero at Telegram, and a private chat has its person's.
  defp chat(%{"id" => "g" <> id, "kind" => kind, "name" => name}),
    do: %{
      "id" => -number(id),
      "title" => name,
      "type" => if(kind == "channel", do: "channel", else: "supergroup")
    }

  defp chat(%{"id" => "p" <> id, "name" => name}),
    do:
      Map.merge(
        %{"id" => number(id), "type" => "private"},
        Map.drop(person(%{"id" => id, "name" => name}), ["id", "is_bot"])
      )

  defp room(id) when is_integer(id) and id < 0, do: "g#{-id}"
  defp room(id), do: "p#{id}"

  defp number(id) do
    case Integer.parse(to_string(id)) do
      {number, ""} -> number
      _not_one -> 0
    end
  end

  ## What the site asks of Telegram

  @doc """
  This module, an adapter of `Req` that answers in Telegram's place, when `token` is a bot of the
  practice chat that plays Telegram; nil for any other.
  """
  @spec stand_in(String.t()) :: module() | nil
  def stand_in(token) do
    with pid when is_pid(pid) <- Process.whereis(World),
         {:ok, %{plays: __MODULE__}} <- World.bot(token) do
      __MODULE__
    else
      _telegrams_own -> nil
    end
  end

  @doc "Answers `request` of a bot, whose token is in its address."
  @spec run(Req.Request.t()) :: {Req.Request.t(), Req.Response.t() | Exception.t()}
  def run(request) do
    ["", "bot" <> token, method] = String.split(request.url.path, "/")
    params = request.body |> IO.iodata_to_binary() |> JSON.decode!()
    {:ok, bot} = World.bot(token)

    case asked(method, params, bot, token) do
      :silent -> {request, Req.TransportError.exception(reason: :timeout)}
      {status, body} -> {request, response(status, body)}
    end
  end

  defp response(status, body),
    do:
      Req.Response.new(
        status: status,
        headers: %{"content-type" => ["application/json"]},
        body: JSON.encode!(body)
      )

  defp asked(_method, _params, %{answers: :denied}, _token), do: refused(401, "Unauthorized")

  defp asked("getMe", _params, bot, _token),
    do:
      done(
        Map.merge(itself(bot), %{
          "can_join_groups" => true,
          "can_read_all_group_messages" => not bot.privacy?
        })
      )

  defp asked("getWebhookInfo", _params, bot, _token), do: done(%{"url" => bot.address || ""})

  defp asked("setWebhook", %{"url" => url, "secret_token" => secret}, _bot, token) do
    :ok = World.point(token, url, secret)
    done(true)
  end

  defp asked("deleteWebhook", _params, _bot, token) do
    :ok = World.point(token, nil, nil)
    done(true)
  end

  defp asked("sendMessage", %{"chat_id" => chat} = params, _bot, token),
    do: token |> World.send(room(chat), payload(params)) |> sent()

  defp asked("editMessageText", %{"chat_id" => chat, "message_id" => id} = params, _bot, token),
    do: token |> World.edit(room(chat), to_string(id), payload(params)) |> sent()

  # A notice belongs to the press it answers, which only the last one can still be.
  defp asked("answerCallbackQuery", %{"callback_query_id" => press} = params, bot, token) do
    case bot.last do
      %{"handle" => ^press, "room" => %{"id" => room}, "from" => %{"id" => person}} ->
        if params["text"],
          do: World.send(token, room, %{"text" => params["text"], "only_for" => person})

        done(true)

      _another ->
        refused(
          400,
          "Bad Request: query is too old and response timeout expired or query ID is invalid"
        )
    end
  end

  defp asked(_method, _params, _bot, _token), do: done(true)

  defp done(result), do: {200, %{"ok" => true, "result" => result}}

  defp refused(status, description, more \\ %{}),
    do:
      {status,
       Map.merge(%{"ok" => false, "error_code" => status, "description" => description}, more)}

  defp sent({:ok, id}), do: done(%{"message_id" => number(id)})
  defp sent({:uncertain, _why}), do: :silent
  defp sent({:down, _why}), do: refused(502, "Bad Gateway")
  defp sent({:denied, _why}), do: refused(401, "Unauthorized")
  defp sent({:refused, _why}), do: refused(400, "Bad Request: chat not found")

  defp sent({:wait, seconds}),
    do:
      refused(429, "Too Many Requests: retry after #{seconds}", %{
        "parameters" => %{"retry_after" => seconds}
      })

  # The words a reader of Telegram sees, and the buttons as the practice page draws them.
  defp payload(params) do
    %{
      "text" => shown(params["text"], ""),
      "buttons" =>
        for(
          row <- params["reply_markup"]["inline_keyboard"] || [],
          button <- row,
          do: %{
            "label" => button["text"],
            "action" => button["callback_data"],
            "url" => button["url"],
            "tone" => Map.get(@tones, button["style"], "plain")
          }
        ),
      "reply_to" => said(params["reply_parameters"]["message_id"]),
      "only_for" => said(params["ephemeral_message_parameters"]["receiver_user_id"])
    }
  end

  defp said(nil), do: nil
  defp said(id), do: to_string(id)

  defp shown("", text), do: text
  defp shown("&lt;" <> rest, text), do: shown(rest, text <> "<")
  defp shown("&gt;" <> rest, text), do: shown(rest, text <> ">")
  defp shown("&quot;" <> rest, text), do: shown(rest, text <> "\"")
  defp shown("&#39;" <> rest, text), do: shown(rest, text <> "'")
  defp shown("&amp;" <> rest, text), do: shown(rest, text <> "&")

  defp shown("<" <> rest, text) do
    [_tag, left] = String.split(rest, ">", parts: 2)
    shown(left, text)
  end

  defp shown(<<next::utf8, rest::binary>>, text), do: shown(rest, <<text::binary, next::utf8>>)
end
