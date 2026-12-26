# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Written do
  @moduledoc """
  A message that came over the kept connection (#51), read into what every platform tells
  (`MishkaAutomation.Channels.Heard`). `MishkaAutomation.Channels.Discord.Gateway` hands it on with the bot's
  own id beside it (`body/2`), since a mention names that one.

  | The message | What was heard |
  |---|---|
  | written to the bot alone | `:direct` |
  | names the bot in its words | `:mention`, without that name |
  | answers a message of the bot | `:reply` |
  | one of these that begins with a command of the bot | `:command` |

  A message of a thread names the thread alone, and a rule of its channel has to hold there too
  (`MishkaAutomation.Channels.Discord.Interaction`). So Discord is asked whose thread it is, once for each such
  message, and one that is not answered is not heard.
  """

  alias MishkaAutomation.Channels.Discord.{Api, Commands, Interaction}
  alias MishkaAutomation.Channels.Discord.Gateway.Payload
  alias MishkaAutomation.Channels.Heard
  alias MishkaAutomation.Channels.Platform.Account

  @threads [10, 11, 12]

  @doc "`message`, as Discord told it to the bot with the id `me`, as the body of a request."
  @spec body(map(), String.t()) :: String.t()
  def body(message, me), do: JSON.encode!(%{"me" => me, "message" => message})

  @doc "What the message in `body`, which arrived `at`, tells `account`."
  @spec heard(String.t(), Account.t(), DateTime.t()) :: {:ok, [Heard.t()]} | {:error, term()}
  def heard(body, account, at) do
    with {:ok, %{"me" => me, "message" => %{"id" => id} = message}} <- JSON.decode(body),
         true <- Payload.for_us?(message, me),
         %{} = told <- told(message, me),
         {:ok, room} <- room(message, account),
         {:ok, heard} <-
           told
           |> Map.merge(%{
             site_id: account.site_id,
             account_id: account.id,
             platform: account.platform,
             event_id: id,
             message_id: id,
             room: room,
             from: from(message),
             at: Interaction.time(id, at)
           })
           |> Heard.builder() do
      {:ok, [heard]}
    else
      nothing when nothing in [false, nil] -> {:ok, []}
      {:ok, _another} -> {:error, :unreadable}
      {:error, why} -> {:error, why}
    end
  end

  defp told(message, me) do
    said = to_string(message["content"])

    text =
      said |> String.replace(~r/<@!?#{Regex.escape(me)}>/, "", global: false) |> words(message)

    if text != "",
      do:
        message
        |> kind(said, me)
        |> meant(text)
        |> Map.put(:reply_to, message["message_reference"]["message_id"])
  end

  defp kind(%{"guild_id" => guild} = message, said, me) when is_binary(guild) do
    case message["referenced_message"] do
      %{"author" => %{"id" => ^me}} -> if named?(said, me), do: :mention, else: :reply
      _another -> :mention
    end
  end

  defp kind(%{"channel_type" => 3}, _said, _me), do: :mention
  defp kind(_alone, _said, _me), do: :direct

  defp named?(said, me), do: String.contains?(said, ["<@#{me}>", "<@!#{me}>"])

  defp meant(kind, "/" <> rest = text) do
    [name | words] = String.split(rest, ~r/\s+/, parts: 2)

    alone? = name in [Commands.cards() | Commands.bare()]

    case alone? or (name in Commands.names() and words not in [[], [""]]) do
      true -> %{kind: :command, command: name, text: Enum.join(words)}
      false -> %{kind: kind, text: text}
    end
  end

  defp meant(kind, text), do: %{kind: kind, text: text}

  # What a person reads of it: Discord writes people, roles and channels as their ids.
  defp words(text, message) do
    people = for %{"id" => id} = user <- List.wrap(message["mentions"]), into: %{}, do: {id, user}

    ~r/<(@[!&]?|#|a?:\w+:)(\d+)>/
    |> Regex.replace(text, fn
      _whole, "#", _id -> "#channel"
      _whole, "@&", _id -> "@role"
      _whole, "@" <> _nick, id -> "@" <> shown(people[id])
      _whole, emoji, _id -> String.trim_leading(emoji, "a")
    end)
    |> String.trim()
  end

  defp shown(nil), do: "somebody"
  defp shown(user), do: Interaction.from(%{"user" => user}).name || "somebody"

  defp from(%{"author" => user, "member" => %{} = member}),
    do: Interaction.from(%{"member" => Map.put(member, "user", user)})

  defp from(%{"author" => user}), do: Interaction.from(%{"user" => user})

  defp room(%{"guild_id" => guild, "channel_id" => id} = message, account)
       when is_binary(guild) do
    case message["channel_type"] do
      type when is_integer(type) and type not in @threads ->
        {:ok, Interaction.room(%{"channel" => %{"id" => id, "type" => type}})}

      _a_thread_or_untold ->
        placed(id, account)
    end
  end

  defp room(%{"channel_id" => id, "channel_type" => type}, _account) when is_integer(type),
    do: {:ok, Interaction.room(%{"channel" => %{"id" => id, "type" => type}})}

  defp room(%{"channel_id" => id}, _account),
    do: {:ok, Interaction.room(%{"channel_id" => id})}

  defp placed(id, %{secrets: %{token: token}}) do
    case Api.call(token, :get, "channel", "/channels/" <> id) do
      {:ok, %{"id" => ^id} = channel} -> {:ok, Interaction.room(%{"channel" => channel})}
      _unanswered -> {:error, :unplaced}
    end
  end
end
