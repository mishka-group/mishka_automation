# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Telegram.Update do
  @moduledoc """
  An update of Telegram read into what every platform tells (`MishkaAutomation.Channels.Heard`).
  Pure: it asks nobody anything.

  | The update | What was heard |
  |---|---|
  | a message in a private chat | `:direct`, or `:command` when it begins with one |
  | in a group, a command of this bot or of no bot by name | `:command` |
  | an answer to one of the bot's messages | `:reply` |
  | the bot's name in it | `:mention`, only while the bot reads every message of its groups |
  | anything else said in a group | `:room`, only then too; it is dropped before that |
  | a button under the bot's message | `:press`; its `handle` is the id Telegram wants answered |
  | the bot was added, made an admin, blocked or taken out | `:added` or `:removed` |
  | a group became a supergroup, which has another id | `:removed` of the old, `:added` of the new |

  A message of another bot is nothing. Somebody who writes as the group itself (an anonymous admin)
  is the group, never a person, so nothing they write can be anybody's.
  """

  alias MishkaAutomation.Channels.Heard

  @kinds %{
    "private" => :direct,
    "group" => :group,
    "supergroup" => :group,
    "channel" => :channel
  }
  @there ~w(member administrator creator restricted)

  @doc "What the decoded `update` tells `account`, which arrived `at`."
  @spec heard(map(), MishkaAutomation.Channels.Platform.Account.t(), DateTime.t()) ::
          {:ok, [Heard.t()]} | {:error, term()}
  def heard(%{"update_id" => id} = update, account, at) do
    update
    |> told(account)
    |> Enum.with_index(fn told, place -> Map.put(told, :event_id, event_id(id, place)) end)
    |> Enum.reduce_while({:ok, []}, fn told, {:ok, built} ->
      case told |> Map.merge(of(account)) |> Map.put_new(:at, at) |> Heard.builder() do
        {:ok, heard} -> {:cont, {:ok, [heard | built]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, built} -> {:ok, Enum.reverse(built)}
      refused -> refused
    end
  end

  def heard(_not_an_update, _account, _at), do: {:error, :no_update}

  defp event_id(id, 0), do: to_string(id)
  defp event_id(id, place), do: "#{id}.#{place}"

  defp of(account),
    do: %{site_id: account.site_id, account_id: account.id, platform: account.platform}

  defp told(%{"message" => %{"migrate_to_chat_id" => new, "chat" => chat}}, _account),
    do: [
      %{kind: :removed, room: room(chat)},
      %{kind: :added, room: room(%{chat | "id" => new})}
    ]

  defp told(%{"message" => %{"chat" => chat} = message}, account) do
    text = message["text"] || message["caption"]

    case {text, from(message)} do
      {nil, _from} -> []
      {_text, nil} -> []
      {text, from} -> message |> meant(text, chat["type"], account) |> said(message, from)
    end
  end

  defp told(%{"callback_query" => %{"message" => message, "data" => data} = query}, _account) do
    case from(%{"from" => query["from"]}) do
      nil ->
        []

      from ->
        [
          %{
            kind: :press,
            room: room(message),
            from: from,
            press: %{action: data, message_id: to_string(message["message_id"])},
            handle: query["id"]
          }
        ]
    end
  end

  defp told(%{"my_chat_member" => %{"chat" => chat} = change}, _account) do
    case {there?(change["old_chat_member"]), there?(change["new_chat_member"])} do
      {same, same} -> []
      {_before, true} -> [%{kind: :added, room: room(chat), from: from(change)}]
      {_before, false} -> [%{kind: :removed, room: room(chat), from: from(change)}]
    end
  end

  defp told(_not_asked_for, _account), do: []

  defp there?(%{"status" => "restricted", "is_member" => member?}), do: member?
  defp there?(%{"status" => status}), do: status in @there
  defp there?(_unsaid), do: false

  defp said(nil, _message, _from), do: []

  defp said(meant, message, from) do
    [
      Map.merge(meant, %{
        room: room(message),
        from: from,
        message_id: to_string(message["message_id"]),
        reply_to: reply_to(message),
        at: DateTime.from_unix!(message["date"])
      })
    ]
  end

  # What the message is to the bot, with the bot's own name taken off.
  defp meant(message, text, type, account) do
    entities = message["entities"] || message["caption_entities"] || []

    case {command(entities, text, account.name), type} do
      {{:mine, command, words}, _anywhere} -> %{kind: :command, command: command, text: words}
      {:another_bots, _anywhere} -> nil
      {:none, "private"} -> %{kind: :direct, text: text}
      {:none, _group} -> in_group(message, entities, text, account)
    end
  end

  defp in_group(message, entities, text, account) do
    named = Enum.find(entities, &names?(&1, text, account))
    unnamed = if named, do: text |> without(named) |> String.trim(), else: text

    cond do
      to_bot?(message, account) -> %{kind: :reply, text: unnamed}
      account.way != "every" -> nil
      named -> %{kind: :mention, text: unnamed}
      true -> %{kind: :room, text: text}
    end
  end

  defp to_bot?(%{"reply_to_message" => %{"from" => %{"id" => id}}}, account),
    do: to_string(id) == account.external_id

  defp to_bot?(_message, _account), do: false

  defp names?(%{"type" => "mention"} = entity, text, account),
    do: same?(cut(text, entity), account.name)

  defp names?(%{"type" => "text_mention", "user" => %{"id" => id}}, _text, account),
    do: to_string(id) == account.external_id

  defp names?(_another, _text, _account), do: false

  # A command stands first; `/ask@shop_bot when` names the bot it is for.
  defp command(entities, text, name) do
    with %{} = entity <-
           Enum.find(entities, &match?(%{"type" => "bot_command", "offset" => 0}, &1)),
         "/" <> called <- cut(text, entity) do
      words = text |> without(entity) |> String.trim()
      called |> String.split("@", parts: 2) |> command_of(words, name)
    else
      _no_command -> :none
    end
  end

  defp command_of([command], words, _name), do: {:mine, command, words}

  defp command_of([command, bot], words, name),
    do: if(same?("@" <> bot, name), do: {:mine, command, words}, else: :another_bots)

  defp same?(one, other) when is_binary(one) and is_binary(other),
    do: String.downcase(one) == String.downcase(other)

  defp same?(_one, _other), do: false

  # Telegram counts in units of UTF-16.
  defp cut(text, %{"offset" => offset, "length" => length}) do
    text |> wide() |> part(offset, length) |> narrow()
  end

  defp without(text, %{"offset" => offset, "length" => length}) do
    wide = wide(text)
    after_it = offset + length

    narrow(part(wide, 0, offset) <> part(wide, after_it, div(byte_size(wide), 2) - after_it))
  end

  defp wide(text), do: :unicode.characters_to_binary(text, :utf8, {:utf16, :big})
  defp narrow(wide), do: :unicode.characters_to_binary(wide, {:utf16, :big}, :utf8)

  defp part(wide, from, length) do
    size = byte_size(wide)
    from = min(from * 2, size)
    binary_part(wide, from, length |> max(0) |> Kernel.*(2) |> min(size - from))
  end

  defp reply_to(%{"reply_to_message" => %{"message_id" => id}}), do: to_string(id)
  defp reply_to(_alone), do: nil

  defp from(%{"sender_chat" => %{"id" => id} = chat}),
    do: %{external_id: "chat:#{id}", name: name(chat)}

  defp from(%{"from" => %{"is_bot" => true}}), do: nil

  defp from(%{"from" => %{"id" => id} = person}),
    do: %{external_id: to_string(id), name: name(person)}

  defp from(_nobody), do: nil

  defp room(%{"chat" => chat} = message), do: Map.put(room(chat), :thread, thread(message))

  defp room(%{"id" => id} = chat),
    do: %{
      external_id: to_string(id),
      name: name(chat),
      kind: Map.get(@kinds, chat["type"], :group)
    }

  defp thread(%{"is_topic_message" => true, "message_thread_id" => id}), do: to_string(id)
  defp thread(_whole_room), do: nil

  defp name(%{"title" => title}) when is_binary(title), do: String.slice(title, 0, 200)

  defp name(person) do
    [person["first_name"], person["last_name"]]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
    |> String.slice(0, 200)
    |> case do
      "" -> person["username"]
      name -> name
    end
  end
end
