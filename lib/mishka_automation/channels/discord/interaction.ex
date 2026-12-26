# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Interaction do
  @moduledoc """
  A request of Discord read into what every platform tells (`MishkaAutomation.Channels.Heard`), and
  what Discord is told at once. Pure: it asks nobody anything.

  | The interaction | What was heard | What is said at once |
  |---|---|---|
  | `/ask` | `:command` | the question, so the room sees what was asked |
  | an `/ask` that holds what looks like a code | `:command`, `alone?` | that it arrived, to its writer alone |
  | `/link` | `:command`, `alone?` | that an answer comes, to its writer alone |
  | `/person` | `:command` | that it arrived, to its writer alone: a bot answers in the room, or nobody does |
  | `/forget` | `:command`, `alone?` | that it arrived, to its writer alone |
  | "Give to the team" on a message | `:mention`, with the words of that message | that it was given, to its giver alone |
  | a button under one of the bot's messages | `:press` | nothing: the message is changed once it was answered |
  | such a button that asks for words | nothing yet | a form with one field |
  | that form, sent | `:press`, with its words | nothing, as for a button |

  Discord waits three seconds for that, and shows an error to the person without it. So it is said by
  the door, and everything else is sent later (`c:MishkaAutomation.Channels.Platform.answer/2`). A
  command in a channel the bot may not write in is told so to its writer, and is not heard: its answer
  could not be shown.

  ## The handle

  The token of an interaction lets whoever holds it answer for a quarter of an hour, to its person
  alone if they wish. The handle of what was heard keeps it with the time and with where the words go: in the place of
  the first answer, which still waits for them, or in a message of their own (`handle/1`).

  ## Rooms

  A thread is a channel of its own in Discord. Here it is the `thread` of the channel it belongs to, so
  a rule of that channel holds in its threads too.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Bitwise

  alias MishkaAutomation.Channels.Discord.{Commands, Words}
  alias MishkaAutomation.Channels.{Heard, Message, People}
  alias MishkaAutomation.Channels.Platform.Account

  @command 2
  @button 3
  @form 5
  @words "words"
  @most_words 2_000
  @threads [10, 11, 12]
  @announcements 5
  # A private chat of more people (3) is a room: others read there.
  @direct_kinds [1]
  # Discord counts its ids from the first second of 2015.
  @epoch_ms 1_420_070_400_000

  @see bsl(1, 10)
  @write bsl(1, 11)
  @write_in_threads bsl(1, 38)

  @only_theirs 64
  @no_previews 4
  @quoted 1_800
  # As many as a server may have.
  @most_roles 250

  @typedoc "What a handle says: where the words go, since when, and the token of the interaction."
  @type handle :: {:first | :more, integer(), String.t()}

  @doc "What the bot is allowed to do in a server, as the invite link asks for it."
  @spec permissions() :: pos_integer()
  def permissions, do: @see + @write + @write_in_threads

  @doc "The interaction in `body`; an error for what is no request of Discord."
  @spec read(String.t()) :: {:ok, map()} | {:error, :unreadable}
  def read(body) do
    case JSON.decode(body) do
      {:ok, %{"type" => type} = interaction} when is_integer(type) -> {:ok, interaction}
      _another -> {:error, :unreadable}
    end
  end

  @doc "What `interaction`, which arrived `at`, tells `account`."
  @spec heard(map(), Account.t(), DateTime.t()) :: {:ok, [Heard.t()]} | {:error, term()}
  def heard(interaction, account, at) do
    with true <- ours?(interaction, account) and writes?(interaction),
         %{} = told <- told(interaction) do
      told
      |> Map.merge(%{
        site_id: account.site_id,
        account_id: account.id,
        platform: account.platform,
        event_id: interaction["id"],
        room: room(interaction),
        from: from(interaction),
        at: time(interaction["id"], at),
        handle: kept(interaction, at)
      })
      |> built()
    else
      _nothing -> {:ok, []}
    end
  end

  defp built(told), do: with({:ok, heard} <- Heard.builder(told), do: {:ok, [heard]})

  defp ours?(%{"application_id" => id}, %{settings: %{application: id}}), do: true
  defp ours?(_another, _account), do: false

  defp told(%{"type" => @command, "data" => %{"type" => 1, "name" => name} = data}) do
    text = typed(data)

    if name in Commands.bare() or name == Commands.cards() or
         (name in [Commands.ask(), Commands.link()] and text != ""),
       do: %{kind: :command, command: name, text: text, alone?: private?(name, text)}
  end

  defp told(%{"type" => @command, "data" => %{"target_id" => id} = data}) do
    case given(data) do
      "" -> nil
      text -> %{kind: :mention, text: text, message_id: id}
    end
  end

  defp told(%{
         "type" => @button,
         "data" => %{"component_type" => 2, "custom_id" => action},
         "message" => %{"id" => message}
       })
       when is_binary(action) and action != "" do
    # One that asks for words is heard with them, once its form was sent.
    if is_nil(form_of(action)), do: %{kind: :press, press: %{action: action, message_id: message}}
  end

  defp told(%{
         "type" => @form,
         "data" => %{"custom_id" => action, "components" => fields},
         "message" => %{"id" => message}
       })
       when is_binary(action) and action != "" and is_list(fields),
       do: %{
         kind: :press,
         press: %{action: action, message_id: message},
         text: words(fields)
       }

  defp told(_not_asked_for), do: nil

  # Discord wraps the field in a label.
  defp words(fields) do
    Enum.find_value(fields, "", fn
      %{"component" => %{"custom_id" => @words, "value" => value}} when is_binary(value) ->
        String.trim(value)

      _another ->
        nil
    end)
  end

  @doc """
  The id Discord keeps on `button`: its action, and the words it asks for when it opens a form, since what a
  press is answered at once is made of the request alone.
  """
  @spec named(map()) :: String.t()
  def named(%{asks: nil, action: action}), do: action
  def named(%{asks: asks, action: action}), do: "form:#{asks}:" <> action

  defp form_of("form:" <> rest) do
    with [asks, action] <- String.split(rest, ":", parts: 2),
         asks when not is_nil(asks) <- Message.asks()[asks],
         do: {asks, action},
         else: (_another -> nil)
  end

  defp form_of(_plain), do: nil

  defp typed(%{"options" => [%{"value" => text} | _none]}) when is_binary(text),
    do: String.trim(text)

  defp typed(_nothing), do: ""

  defp given(%{"target_id" => id, "resolved" => %{"messages" => messages}}),
    do: messages |> get_in([id, "content"]) |> to_string() |> String.trim()

  defp given(_nothing), do: ""

  # What only its writer sees: nobody else reads a code in it.
  defp private?(name, text),
    do:
      name in [Commands.link(), Commands.forget(), Commands.cards()] or
        text |> String.split() |> Enum.any?(&People.code?/1)

  @doc "The room of what happened, from the channel Discord names with it, or its id alone."
  @spec room(map()) :: map()
  def room(%{"channel" => %{"type" => type, "parent_id" => parent, "id" => id}})
      when type in @threads and is_binary(parent),
      do: %{external_id: parent, kind: :group, thread: id}

  def room(%{"channel" => %{"type" => type, "id" => id}}) when type in @direct_kinds,
    do: %{external_id: id, kind: :direct}

  def room(%{"channel" => %{"id" => id} = channel}),
    do: %{
      external_id: id,
      name: name(channel["name"]),
      kind: if(channel["type"] == @announcements, do: :channel, else: :group)
    }

  def room(%{"channel_id" => id} = interaction),
    do: %{external_id: id, kind: if(interaction["guild_id"], do: :group, else: :direct)}

  defp name(name) when is_binary(name) and name != "", do: String.slice("#" <> name, 0, 200)
  defp name(_unnamed), do: nil

  @doc """
  Who did it. In a server a person has a name of that server; everywhere one they show, and one they sign
  in with.
  """
  @spec from(map()) :: map()
  def from(%{"member" => %{"user" => user} = member}),
    do: user |> person(member["nick"]) |> Map.put(:roles, roles(member["roles"]))

  def from(%{"user" => user}), do: person(user, nil)

  defp person(%{"id" => id} = user, nick) do
    name = Enum.find([nick, user["global_name"], user["username"]], &(is_binary(&1) and &1 != ""))
    %{external_id: id, name: name && String.slice(name, 0, 200), bot?: user["bot"] == true}
  end

  # Discord tells the ids alone. A person has none in a private chat.
  defp roles(roles) when is_list(roles),
    do: roles |> Enum.filter(&is_binary/1) |> Enum.take(@most_roles)

  defp roles(_untold), do: []

  @doc "When Discord made what has the id `id`; `at` when it is no id of Discord's."
  @spec time(String.t(), DateTime.t()) :: DateTime.t()
  def time(id, at) do
    with {number, ""} <- Integer.parse(id),
         {:ok, made} <- DateTime.from_unix(bsr(number, 22) + @epoch_ms, :millisecond) do
      made
    else
      _another -> at
    end
  end

  ## What is said at once

  @doc "What Discord is answered at once: a map in the shape of its answers."
  @spec answer(map(), Account.t()) :: map()
  def answer(interaction, account) do
    cond do
      not ours?(interaction, account) ->
        alone(gettext("This does not work any more."))

      not writes?(interaction) ->
        alone(gettext("I may not write here. Ask an admin of this server."))

      true ->
        said(interaction)
    end
  end

  defp said(%{"type" => @button, "data" => %{"custom_id" => action}}) do
    case form_of(to_string(action)) do
      {asks, action} -> form(asks, action)
      nil -> %{"type" => 6}
    end
  end

  defp said(%{"type" => type}) when type in [@button, @form], do: %{"type" => 6}

  defp said(%{"type" => @command, "data" => %{"target_id" => _message} = data}) do
    case given(data) do
      "" -> alone(gettext("This message has no words I could give to the team."))
      _words -> alone(gettext("The team has this message now."))
    end
  end

  defp said(interaction) do
    case told(interaction) do
      nil ->
        alone(gettext("This does not work any more."))

      %{command: "link"} ->
        %{"type" => 5, "data" => %{"flags" => @only_theirs}}

      %{alone?: true} ->
        alone(gettext("It arrived. Only you see this."))

      %{command: "person"} ->
        alone(gettext("It arrived. Only you see this."))

      %{text: text} ->
        message(%{"content" => quoted(text), "flags" => @no_previews})
    end
  end

  # Discord takes 45 letters for a title and for a label.
  defp form(asks, action) do
    field = %{
      "type" => 4,
      "custom_id" => @words,
      "style" => 2,
      "required" => true,
      "max_length" => @most_words
    }

    label = asks |> Message.asked() |> String.slice(0, 45)

    %{
      "type" => 9,
      "data" => %{
        "custom_id" => action,
        "title" => gettext("A decision") |> String.slice(0, 45),
        "components" => [%{"type" => 18, "label" => label, "component" => field}]
      }
    }
  end

  defp alone(sentence), do: message(%{"content" => sentence, "flags" => @only_theirs})

  defp message(data),
    do: %{"type" => 4, "data" => Map.put(data, "allowed_mentions", %{"parse" => []})}

  # The question as a quote, cut where one message ends.
  defp quoted(text) do
    text
    |> String.split("\n")
    |> Enum.map_join("\n", &("> " <> Words.escape(&1)))
    |> cut()
  end

  defp cut(text),
    do: if(String.length(text) > @quoted, do: String.slice(text, 0, @quoted) <> "…", else: text)

  # Discord says with every interaction what the bot may do where it came from.
  defp writes?(%{"guild_id" => guild, "app_permissions" => may} = interaction)
       when is_binary(guild) and is_binary(may) do
    needed = @see + if(thread?(interaction), do: @write_in_threads, else: @write)

    case Integer.parse(may) do
      {may, ""} -> band(may, needed) == needed
      _unsaid -> true
    end
  end

  defp writes?(_direct), do: true

  defp thread?(%{"channel" => %{"type" => type}}), do: type in @threads
  defp thread?(_channel), do: false

  ## The handle

  defp kept(interaction, at) do
    where = if match?(%{"type" => 5}, said(interaction)), do: "first", else: "more"
    Enum.join([where, DateTime.to_unix(at), interaction["token"]], ":")
  end

  @doc "What the handle of an event says, or nil when it is none of Discord's."
  @spec handle(String.t() | nil) :: handle() | nil
  def handle(handle) do
    with [where, at, token] when where in ["first", "more"] <-
           String.split(handle || "", ":", parts: 3),
         {at, ""} <- Integer.parse(at) do
      {if(where == "first", do: :first, else: :more), at, token}
    else
      _none -> nil
    end
  end
end
