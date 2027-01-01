# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Chat do
  @moduledoc """
  A chat and the bots that live in its rooms (#22, #58): a message becomes an item of a mailbox, and what
  comes of the item goes back to the room and the thread it was asked in.

  ## Hearing

  `hear/1` finds who lives in the room (`MishkaAutomation.ChannelRoom`): the lead of its team, or its one bot. An
  archived one hears nothing. The item knows the message by its account and its event (`event_key`), so one
  message is one item for good, however often it is told.

  | Who wrote | They are | Their message is |
  |---|---|---|
  | somebody who linked no account, and anybody in a room others read | a guest (`MishkaAutomation.Bots.Guests`) | a question |
  | a linked person in a private chat | themselves, with what they may do | work, when the rule `work` of the room lets them give it (for "editors", whoever may change bots), else a question |

  What a platform showed to its writer alone (`alone?` of `MishkaAutomation.Channels.Heard`), as a link code that was
  mistyped, wakes nobody: the answer comes later, and everybody in the room would read it.

  How much one person and one room start in a day is counted with the workflows
  (`MishkaAutomation.Channels.Taking`). The bot's own limits come after it. A room whose rule says that no answer goes
  out wakes nobody.

  ## Answering

  `way/2` asks `MishkaAutomation.Channels.Reply` for every answer of a bot, before its item ends: one that may not go
  by itself waits as a draft with the reason. `ended/2` says it, in the transaction that ends the item, so an
  item that ended and its message are both there or neither is. What a person sent, or wrote in the bot's place,
  was looked at already, and is held back only by a rule that nothing goes out.

  A wake reads no more than whoever asked may, since its run holds it (`MishkaAutomation.Hooks.BotGuest`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotItem, ChannelRoom, Channels}
  alias MishkaAutomation.Bots.{Forget, Mail, Page, Teams}
  alias MishkaAutomation.Channels.{Accounts, Heard, People, Reply, Rooms, Rules, Taking}
  alias MishkaAutomation.Hooks.BotWords

  require Ash.Query

  @engine %{private: %{ash_oban?: true}}
  @letters 4_000
  @an_hour 3_600_000
  # A command that only means "I ask you", so its name is no part of what was asked.
  @asks ["ask"]

  ## Hearing

  @doc "Gives `heard` to whoever lives in its room, and answers what the log of the chat says, or nil when nobody does."
  @spec hear(Heard.t()) :: Channels.outcome() | nil
  def hear(%{room: %{id: id}} = heard) when is_binary(id) do
    with false <- heard.alone?,
         text when text != "" <- text(heard),
         room = Taking.room(heard),
         {:lives, bot_id} <- lives(room) do
      heard(bot_id, room, heard, text)
    else
      :leaderless ->
        note("The team that lives here has no lead, so nobody reads it.")

      _nobody_or_nothing ->
        nil
    end
  end

  def hear(_no_room), do: nil

  defp text(%{kind: :command, command: command, text: text}) when command not in @asks,
    do: String.trim("/#{command} #{text}")

  defp text(%{text: text}), do: String.trim(text)

  defp lives(%{team_id: id, site_id: site_id}) when is_binary(id) do
    case Teams.get(id, site_id) do
      nil -> :nobody
      %{lead_id: nil} -> :leaderless
      %{lead_id: lead_id} -> {:lives, lead_id}
    end
  end

  defp lives(%{bot_id: id, site_id: site_id}) when is_binary(id) do
    Bot
    |> Ash.Query.filter(id == ^id and is_nil(archived_at))
    |> Ash.exists?(tenant: site_id, authorize?: false)
    |> if(do: {:lives, id}, else: :nobody)
  end

  defp lives(_nobody), do: :nobody

  defp heard(bot_id, %{account: account} = room, heard, text) do
    cond do
      known?(heard) ->
        taken()

      Rules.reply(account, room) == "never" ->
        note("No answer goes out in this room, so its bot was not woken.")

      not asks?(account, heard) ->
        held = [Rules.of(account).ask]
        Taking.told_once(heard, Rules.why(held, heard.from.user_id), {:refused, @an_hour})
        note("A bot lives here, and who wrote it may not ask it.")

      whose = Taking.over(heard, Rules.of(account)) ->
        Taking.told_enough(heard, whose)
        note("A bot lives here, and today's limit is reached.")

      true ->
        {:ok, _item} = Mail.hear(heard.site_id, said(bot_id, room, heard, text))
        taken()
    end
  end

  @doc """
  Somebody asked for a person (`MishkaAutomation.Hooks.BotWords`): the bot of the room is silent for them, their
  wish stands in its mailbox, and whoever answers for it is told where they wait. It is their talk alone: others in
  the room are still answered. Nil where no bot lives, so a workflow may take the message.
  """
  @spec person(Heard.t()) :: Channels.outcome() | nil
  def person(%{room: %{id: id}} = heard) when is_binary(id) do
    with false <- Map.get(heard, :alone?, false),
         room = Taking.room(heard),
         {:lives, bot_id} <- lives(room) do
      person(bot_id, room, heard)
    else
      _nobody_or_nothing -> nil
    end
  end

  def person(_no_room), do: nil

  defp person(bot_id, %{account: account} = room, heard) do
    cond do
      known?(heard) ->
        note("A person was asked for.")

      Rules.reply(account, room) == "never" ->
        note("No answer goes out in this room, so no person was asked.")

      whose = Taking.over(heard, Rules.of(account)) ->
        Taking.told_enough(heard, whose)
        note("A person was asked for, and today's limit is reached.")

      true ->
        said =
          bot_id
          |> said(room, heard, gettext("Asks to talk to a person."))
          |> Map.put(:wake, false)

        {:ok, item} = Mail.hear(heard.site_id, said)
        Mail.wants_person(item, Rooms.label(room, account))

        aside(
          item,
          gettext(
            "A person takes over. Their answer comes here, and I am silent until they give the talk back to me."
          ),
          "person"
        )

        note("They asked for a person, and the bot is silent for them.")
    end
  end

  @doc """
  Lets go of what whoever wrote `heard` said on its account, and tells them alone what went and what stays
  (`MishkaAutomation.Bots.Forget`). It is the site that answers, as to a link code, so a room's rule for answers
  does not silence it.
  """
  @spec forget(Heard.t()) :: Channels.outcome()
  def forget(%{site_id: site_id, account_id: account_id, room: room, from: from} = heard) do
    kept =
      Forget.writer(%{site_id: site_id, account_id: account_id, external_id: from.external_id})

    # In a private chat there is nobody else, and nothing is written of who they are.
    alone = if room.kind == :direct, do: %{}, else: %{only_for: from.external_id}

    message =
      Map.merge(alone, %{
        text: Enum.join([forgotten() | kept], " "),
        handle: heard.handle,
        thread: room.thread
      })

    Channels.deliver(site_id, room.id, message, "forgot:" <> Taking.event_key(heard))
    Map.put(note("Somebody asked to be forgotten, and what they wrote is gone."), :forget, true)
  end

  defp forgotten,
    do:
      gettext(
        "What you wrote to me is deleted, with my answers to it and the link to your account if there was one. What stays has none of your words: that a message came, and what I did and when, which the site has to keep. What a person of the site decided or wrote down stays with them."
      )

  defp known?(heard) do
    BotItem
    |> Ash.Query.filter(event_key == ^Taking.event_key(heard))
    |> Ash.exists?(tenant: heard.site_id, authorize?: false)
  end

  defp said(bot_id, room, heard, text) do
    heard
    |> writer(room)
    |> Map.merge(%{
      bot_id: bot_id,
      text: cut(text),
      event_key: Taking.event_key(heard),
      talk: "chat:" <> room.id <> ":" <> hash(heard.from.external_id),
      room: room.id,
      thread: heard.room.thread,
      message_id: heard.message_id
    })
  end

  # Others read the answer in a room, so whoever asks there is a guest.
  defp writer(%{room: %{kind: :direct}, from: %{user_id: user_id}} = heard, room)
       when is_binary(user_id) do
    case People.person(user_id, heard.site_id) do
      nil -> guest(heard)
      person -> %{from_id: person.id, kind: kind(person, heard, room)}
    end
  end

  defp writer(heard, _room), do: guest(heard)

  defp guest(%{account_id: account_id, from: from}),
    do: %{guest: account_id <> ":" <> from.external_id, guest_name: from.name, kind: :question}

  defp kind(person, %{from: %{roles: roles}}, %{account: account} = room) do
    writer = %{roles: roles, person: person, editor?: &Page.may_write?/1}
    if Rules.let_in?(account, Rules.works(account, room), writer), do: :work, else: :question
  end

  defp asks?(account, %{from: from, site_id: site_id}) do
    held = [Rules.of(account).ask]
    person = if Rules.by_person?(held), do: People.person(from.user_id, site_id)

    Rules.let_in?(account, held, %{roles: from.roles, person: person, editor?: &Page.may_write?/1})
  end

  defp cut(text) do
    case String.length(text) > @letters do
      true -> String.slice(text, 0, @letters - 1) <> "…"
      false -> text
    end
  end

  @doc "What a writer is known by in the name of their talk."
  @spec hash(String.t()) :: String.t()
  def hash(id),
    do: :sha256 |> :crypto.hash(id) |> Base.encode16(case: :lower) |> String.slice(0, 32)

  defp taken, do: note("A bot has it in its mailbox.")
  defp note(sentence), do: %{by: "bot", note: sentence}

  ## Answering

  @doc "The room `item` came from with its account, or nil: it came from no chat, or the room is gone."
  @spec room(BotItem.t()) :: ChannelRoom.t() | nil
  def room(%{event_key: key, room: id, site_id: site_id}) when is_binary(key) do
    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one!()
    |> Ash.load!(:account, tenant: site_id, authorize?: false)
  end

  def room(_no_chat), do: nil

  @doc "How `text`, what the bot answers to `item`, goes out in its room (`MishkaAutomation.Channels.Reply.way/3`)."
  @spec way(BotItem.t(), String.t()) :: Reply.way()
  def way(item, text), do: item |> room() |> way(item, text)

  defp way(nil, _item, _text),
    do: {:never, gettext("The chat it was asked in is not here any more.")}

  defp way(%{account: %{state: :disconnected}}, _item, _text),
    do: {:never, gettext("The chat it was asked in is disconnected.")}

  defp way(%{out_at: %DateTime{}}, _item, _text),
    do: {:never, gettext("The chat account is not in this room any more.")}

  defp way(room, item, text) do
    Reply.way(room, %{text: text}, %{
      run_id: item.run_id,
      answered: 0,
      read_more?: false,
      other_words?: item.read_outside,
      writer: %{name: item.guest_name, external_id: external_id(item), person: item.from_id}
    })
  end

  defp external_id(%{guest: guest}) when is_binary(guest),
    do: guest |> String.split(":", parts: 2) |> List.last()

  defp external_id(_linked), do: nil

  @doc """
  Tells the chat of `item`, which just ended, what came of it. `by` is who ended it:

    * `:bot`, when its answer goes out by itself: `way/2` was asked before;
    * `:person`, who sent it or wrote it: an error when nothing goes out there. One they closed is said to be
      closed where it can be, and is closed all the same where it cannot. With `said`, in their own words, it is an
      error where nothing goes out;
    * `:nobody`: only the fixed sentence of a limit or of no answer, where the room lets it go by itself.
  """
  @spec ended(BotItem.t(), :bot | :person | :nobody, String.t() | nil) ::
          :ok | {:error, String.t()}
  def ended(item, by, said \\ nil)
  def ended(%{event_key: nil}, _by, _said), do: :ok

  def ended(item, :bot, _said), do: own_words(item)

  def ended(%{state: :closed} = item, :person, nil) do
    case way(item, closed()) do
      {:never, _why} -> :ok
      _by_a_person -> put(item, closed())
    end
  end

  def ended(%{state: :closed} = item, :person, said) do
    case way(item, said) do
      {:never, why} -> {:error, why}
      _by_a_person -> put(item, said)
    end
  end

  def ended(item, :person, _said) do
    case way(item, item.answer) do
      {:never, why} -> {:error, why}
      _looked_at -> if item.answered_by_id, do: put(item, item.answer), else: own_words(item)
    end
  end

  def ended(%{state: :failed} = item, :nobody, _said) do
    with {:say, text} <- Mail.reply(item), do: aside(item, text, "ended")
    :ok
  end

  def ended(_item, :nobody, _said), do: :ok

  defp closed, do: gettext("A person read this and closed it without an answer.")

  @doc "Tells the chat of `item` a fixed sentence once for `what`, when the room lets an answer go by itself."
  @spec aside(BotItem.t(), String.t(), String.t()) :: :ok
  def aside(item, text, what) do
    if way(%{item | read_outside: false}, text) == :alone, do: put(item, text, what)
    :ok
  end

  # The first thing a bot says to somebody begins with what it is.
  defp own_words(item) do
    case introduced?(item) do
      true ->
        put(item, item.answer)

      false ->
        with :ok <- put(item, introduction(item) <> "\n\n" <> item.answer) do
          item
          |> Ash.Changeset.for_update(:introduced, %{}, tenant: item.site_id, authorize?: false)
          |> Ash.update!()

          :ok
        end
    end
  end

  defp introduced?(%{talk: talk, bot_id: bot_id, site_id: site_id}) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot_id and talk == ^talk and introduced)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp introduction(item) do
    %{account: account} = room(item)
    {person, forget} = words(account)

    gettext(
      ~s(I am a bot: an AI writes my answers. For a person write "{$person}". What you write here is kept for up to {$days} days; write "{$forget}" and it is deleted now.),
      person: person,
      forget: forget,
      days: account.keep_days
    )
    |> MishkaCmsCore.Localized.unmark()
  end

  # An account that hears no plain message hears a command.
  defp words(account) do
    with {:ok, platform} <- Accounts.platform(account),
         false <- hears_words?(platform.info(), account, platform) do
      {"/person", "/forget"}
    else
      _it_hears_words -> {BotWords.person(), BotWords.forget()}
    end
  end

  # A platform that keeps a connection hears plain messages over it alone, so only of an account that has it.
  defp hears_words?(%{hears: hears, listens: listens}, account, platform) do
    :direct in hears and
      (:socket not in listens or Accounts.value(account, platform, nil).listening == :socket)
  end

  # An item that is opened again and ends once more says something new.
  defp put(item, text),
    do: put(item, text, item.ended_at |> DateTime.to_unix(:microsecond) |> to_string())

  defp put(item, text, what) do
    message = %{text: text, reply_to: item.message_id, thread: item.thread, calls: :nobody}

    with {:ok, _delivery} <-
           Channels.deliver(item.site_id, item.room, message, "bot:#{item.id}:#{what}"),
         do: :ok
  end
end
