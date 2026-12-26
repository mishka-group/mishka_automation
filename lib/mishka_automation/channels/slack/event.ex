# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Slack.Event do
  @moduledoc """
  A request of Slack read into what every platform tells (`MishkaAutomation.Channels.Heard`). Pure: it
  asks nobody anything.

  | The request | What was heard |
  |---|---|
  | `message` in a direct message | `:direct` |
  | `app_mention`, in a channel the app was invited to | `:mention` |
  | either of them, when its words begin with `/ask` or another command | `:command` |
  | `block_actions`, a button under one of the bot's messages | `:press` |
  | `member_joined_channel` of the bot itself | `:added` |
  | `channel_left`, `group_left` | `:removed` |

  Slack gives the id of a room and of a person and seldom a name, so both are named afterwards
  (`c:MishkaAutomation.Channels.Platform.named/2`).

  A message of a channel belongs to a thread, the one it was written in or the one it begins, so an
  answer to it never stands in the channel itself. A message of another bot, a change of a message and
  a removed one are nothing. An event of another workspace that has the same app is nothing too.
  """

  alias MishkaAutomation.Channels.Heard
  alias MishkaAutomation.Channels.Platform.Account

  @written [nil, "file_share", "thread_broadcast"]
  # What Slack calls a room it does not name.
  @unnamed ~w(directmessage privategroup)

  @doc "What `body`, which arrived `at`, tells `account`; an error for what is no request of Slack."
  @spec heard(String.t(), Account.t(), DateTime.t()) :: {:ok, [Heard.t()]} | {:error, term()}
  def heard(body, account, at) do
    with {:ok, request} <- read(body) do
      case told(request, account) do
        nil -> {:ok, []}
        told -> told |> Map.merge(of(account)) |> Map.put_new(:at, at) |> built()
      end
    end
  end

  @doc "The request in `body`: JSON, or JSON in the field `payload` of a form for a button."
  @spec read(String.t()) :: {:ok, map()} | {:error, :unreadable}
  def read("payload=" <> _rest = form) do
    case Plug.Conn.Query.decode(form) do
      %{"payload" => json} when is_binary(json) -> decoded(json)
      _another -> {:error, :unreadable}
    end
  end

  def read(json), do: decoded(json)

  defp decoded(json) do
    case JSON.decode(json) do
      {:ok, %{"type" => _what} = request} -> {:ok, request}
      _another -> {:error, :unreadable}
    end
  end

  defp built(told), do: with({:ok, heard} <- Heard.builder(told), do: {:ok, [heard]})

  defp of(account),
    do: %{site_id: account.site_id, account_id: account.id, platform: account.platform}

  defp told(
         %{"type" => "event_callback", "event_id" => id, "event" => event} = request,
         account
       ) do
    with true <- ours?(request, account),
         %{} = told <- happened(event, account) do
      Map.put(told, :event_id, id)
    else
      _nothing -> nil
    end
  end

  defp told(
         %{
           "type" => "block_actions",
           "user" => %{"id" => person},
           "container" => %{"channel_id" => channel, "message_ts" => message},
           "actions" => [%{"value" => value, "action_ts" => at} | _more]
         } = press,
         _account
       )
       when is_binary(value) and value != "" do
    %{
      event_id: Enum.join(["press", channel, message, person, at], ":"),
      kind: :press,
      room:
        channel |> room(name(press["channel"])) |> Map.put(:thread, thread(press["container"])),
      from: %{external_id: person},
      press: %{action: value, message_id: message},
      at: time(at)
    }
  end

  defp told(_not_asked_for, _account), do: nil

  # Slack says whose installation of the app an event is for.
  defp ours?(%{"authorizations" => [_one | _more] = installations}, %{external_id: id})
       when is_binary(id),
       do: Enum.any?(installations, &(&1["user_id"] == id))

  defp ours?(_unsaid, _account), do: true

  defp happened(%{"bot_id" => bot}, _account) when is_binary(bot), do: nil

  defp happened(%{"type" => "app_mention"} = message, account) do
    text = message["text"] |> without(account.external_id) |> words()
    room = room(message["channel"])

    message
    |> written(:mention, text)
    |> in_room(Map.put(room, :thread, message["thread_ts"] || message["ts"]))
  end

  defp happened(
         %{"type" => "message", "channel_type" => "im", "user" => user} = message,
         %{external_id: bot}
       )
       when user != bot do
    room = message["channel"] |> room() |> Map.put(:thread, message["thread_ts"])

    case message["subtype"] in @written do
      true -> message |> written(:direct, words(message["text"])) |> in_room(room)
      false -> nil
    end
  end

  defp happened(%{"type" => "member_joined_channel", "user" => bot} = event, %{external_id: bot}),
    do: %{kind: :added, room: room(event["channel"]), from: from(event["inviter"])}

  defp happened(%{"type" => type, "channel" => channel}, _account)
       when type in ~w(channel_left group_left),
       do: %{kind: :removed, room: room(channel)}

  defp happened(_not_for_it, _account), do: nil

  defp written(_message, _kind, ""), do: nil

  defp written(%{"user" => user, "ts" => ts}, kind, text) do
    text
    |> meant(kind)
    |> Map.merge(%{from: from(user), message_id: ts, at: time(ts)})
  end

  defp written(_nobody, _kind, _text), do: nil

  defp in_room(nil, _room), do: nil
  defp in_room(told, room), do: Map.put(told, :room, room)

  defp meant(text, kind) do
    case Regex.run(~r|\A/([A-Za-z][\w-]{0,63})(?:\s+(.*))?\z|su, text) do
      [_whole, command] -> %{kind: :command, command: command, text: ""}
      [_whole, command, rest] -> %{kind: :command, command: command, text: rest}
      nil -> %{kind: kind, text: text}
    end
  end

  defp room(id, name \\ nil),
    do: %{external_id: id, name: name, kind: if(direct?(id), do: :direct, else: :group)}

  defp direct?(id), do: String.starts_with?(id, "D")

  defp name(%{"name" => name}) when is_binary(name) and name not in @unnamed, do: "#" <> name
  defp name(_unnamed), do: nil

  defp thread(%{"thread_ts" => thread}), do: thread
  defp thread(_none), do: nil

  defp from(id) when is_binary(id) and id != "", do: %{external_id: id}
  defp from(_nobody), do: nil

  # Slack's times are seconds, a dot and a number that makes the message's id its own.
  defp time(ts) do
    with [seconds | _rest] <- ts |> to_string() |> String.split("."),
         {seconds, ""} <- Integer.parse(seconds),
         {:ok, at} <- DateTime.from_unix(seconds) do
      at
    else
      _unreadable -> DateTime.utc_now()
    end
  end

  # The first mention of the bot itself is how it was called, not what was said.
  defp without(text, bot) when is_binary(text) and is_binary(bot),
    do: String.replace(text, ~r/<@#{Regex.escape(bot)}(\|[^<>]*)?>/, "", global: false)

  defp without(text, _bot), do: text

  @doc """
  What a person reads of a text as Slack sends it: `<@U1>`, `<#C1|name>`, `<!here>` and
  `<https://…|words>` are written out, and `&`, `<` and `>` are themselves again.
  """
  @spec words(String.t() | nil) :: String.t()
  def words(nil), do: ""

  def words(text) do
    ~r/<([^<>]+)>/
    |> Regex.replace(text, fn _whole, inside ->
      inside |> String.split("|", parts: 2) |> named()
    end)
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
    |> String.trim()
  end

  defp named(["#" <> _channel, name]) when name != "", do: "#" <> name
  defp named(["@" <> _person, name]), do: "@" <> name
  defp named(["!subteam^" <> _group, name]), do: name
  defp named(["!" <> _date, words]), do: words
  defp named(["!" <> all]), do: "@" <> all
  defp named(["mailto:" <> _address, words]), do: words
  defp named([url, words]), do: link(url, words)
  defp named([alone]), do: alone

  defp link(url, words) do
    case url
         |> String.trim_trailing("/")
         |> String.ends_with?(String.trim_trailing(words, "/")) do
      true -> url
      false -> "#{words} (#{url})"
    end
  end
end
