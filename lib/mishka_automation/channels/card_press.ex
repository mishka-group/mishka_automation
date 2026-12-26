# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.CardPress do
  @moduledoc """
  A button of a decision card that was pressed in a chat, and the words that some of them want (#22, ADR 0096).

  ## A press

  It counts only when all of this holds, asked in this order:

    1. its code is of a card that was put in this room of this account, and it was pressed on the
       message of that card;
    2. who pressed it is linked (`MishkaAutomation.Channels.People`), and is the person the card was sent to
       where it is in somebody's own chat;
    3. the card still waits;
    4. it may be answered with this button here, asked again of the card and the room's rule as they are now;
    5. it is still what its message shows, else it is written anew, with new buttons;
    6. the answer itself is taken: it is the wait's own `:answer` as that person, so the rights, the
       lock and the "answered once" of the admin hold here too.

  Anything else is a short sentence to whoever pressed, and changes nothing. A card is answered once
  however often its button is pressed.

  ## A button that wants words

  "Reject", "Ask for changes" and "Answer" want words. A platform with a form of its own (`forms?` of
  `MishkaAutomation.Channels.Platform`) sends them with the press. Elsewhere the bot asks in a message, and what
  the same person answers to that very message, or in the thread of the card, within an hour is the words. Nothing
  else they write is taken for them, and words the card does not take are said so and may be sent again.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :card]` for each press and each such answer, with `:count`, and
      `:site_id`, `:account_id` and `:outcome`: `:answered`, `:asked`, `:guest`, `:not_theirs`, `:admin_only`,
      `:late`, `:changed`, `:refused` or `:unknown`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelCard, ChannelDelivery, Channels, Plugins, Scope}
  alias MishkaAutomation.Channels.{CardButtons, Cards, Heard, People}
  alias MishkaAutomation.Decisions.CardForm
  alias MishkaAutomation.Resources.Changes.KeepAnswer
  alias MishkaCmsCore.Localized

  @card [:mishka_cms, :automation_channel, :card]
  @engine %{private: %{ash_oban?: true}}
  @an_hour 3_600
  @a_day 86_400

  @typedoc "How it went, and what whoever did it is told; no words when the bot asks for theirs."
  @type outcome :: {atom(), String.t() | nil}

  @doc "The telemetry event of a press, see the moduledoc."
  @spec card_event() :: [atom()]
  def card_event, do: @card

  @doc """
  Answers the card the pressed button of `heard` is of, and says how it went, or nil when the button is of no
  card.
  """
  @spec pressed(Heard.t()) :: outcome() | nil
  def pressed(%{press: %{action: "c:" <> rest}} = heard) do
    case String.split(rest, ":") do
      [code, word] -> code |> found(heard) |> judged(word, heard) |> told(heard)
      _of_another -> nil
    end
  end

  def pressed(_heard), do: nil

  # The card of the code, in this very room and message.
  defp found(code, heard) do
    hash = People.hash(code)
    room_id = heard.room.id

    card =
      ChannelCard
      |> Ash.Query.for_read(:engine_read, %{}, call(heard.site_id))
      |> Ash.Query.filter(code_hash == ^hash and room_id == ^room_id)
      |> Ash.read_one!()

    if card && heard.press.message_id in Cards.message_ids(card), do: loaded(card)
  end

  defp loaded(card),
    do: Ash.load!(card, [:wait, room: :account], tenant: card.site_id, authorize?: false)

  defp judged(nil, _word, _heard),
    do: {:unknown, gettext("This button does not work any more.")}

  defp judged(%{wait: wait} = card, word, heard) do
    person = People.person(heard.from.user_id, heard.site_id)
    choices = Cards.choices(card.room, wait)
    choice = Enum.find(choices, &(&1.word == word))

    cond do
      is_nil(person) ->
        {:guest,
         gettext("You cannot answer this: your account of the site is not linked to this chat.")}

      card.person_id not in [nil, person.id] ->
        {:not_theirs, gettext("This card was sent to somebody else.")}

      wait.state != :open ->
        {:late,
         Localized.unmark(gettext("It does not wait any more. {$how}", how: Cards.how(wait)))}

      is_nil(choice) ->
        {:admin_only, Cards.admin_only()}

      card.version != Cards.version(wait) ->
        Cards.again(card, wait)
        {:changed, gettext("This card changed. Read it again, then answer.")}

      choice.asks != nil and heard.text == "" ->
        ask(card, choice, person, heard)

      true ->
        answer(card, choice, person, heard)
    end
  end

  defp answer(%{wait: wait}, %{word: word}, person, heard) do
    options = [context: KeepAnswer.in_chat(heard.platform)]

    with {:ok, answer} <- CardButtons.answer(wait, word, heard.text),
         {:ok, answered} <- Scope.update(wait, :answer, %{answer: answer}, person, options) do
      {:answered, Localized.unmark(done(answered.answer))}
    else
      {:error, sentence} when is_binary(sentence) -> {:refused, sentence}
      {:error, %Ash.Error.Forbidden{}} -> {:not_theirs, gettext("You cannot answer this.")}
      {:error, refused} -> {:refused, why(refused)}
    end
  end

  defp done(%{"answer" => "approved"}), do: gettext("Approved.")
  defp done(%{"answer" => "rejected"}), do: gettext("Rejected.")
  defp done(%{"answer" => "changes"}), do: gettext("Sent back for changes.")
  defp done(_a_form), do: gettext("Your answer is taken.")

  defp why(%{errors: [%{message: message} | _more]}) when is_binary(message),
    do: Localized.unmark(message)

  defp why(_refused), do: gettext("You cannot answer this.")

  ## The words of a button

  # Whoever may not answer the card is told so now, not after they wrote.
  defp ask(%{wait: wait} = card, choice, person, heard) do
    cond do
      forms?(heard.platform) ->
        {:refused, gettext("Write it in the form that the button opens.")}

      match?({:error, _refused}, CardForm.card(wait.id, person)) ->
        {:not_theirs, gettext("This decision is not one you may answer.")}

      true ->
        key = Enum.join([asking(heard), choice.word, card.id, short(heard.event_id)], ":")

        message = %{
          text: Localized.unmark(CardButtons.asked(wait, choice) <> in_a_room(heard, card)),
          reply_to: heard.press.message_id,
          thread: heard.room.thread,
          wants_reply: if(heard.room.kind == :direct, do: :direct, else: :group),
          handle: heard.handle
        }

        Channels.deliver(heard.site_id, heard.room.id, message, key)
        {:asked, nil}
    end
  end

  # Others are in a room, and one that tells the bot no answers hears its name alone.
  defp in_a_room(%{room: %{kind: :direct}}, _card), do: ""

  defp in_a_room(heard, %{room: %{account: account}}) do
    {:ok, platform} = Plugins.fetch(:platforms, heard.platform)
    whom = gettext("This is for {$name}.", name: heard.from.name || gettext("who pressed"))

    case :reply in platform.info().hears do
      true ->
        "\n" <> whom

      false ->
        "\n" <>
          whom <>
          " " <>
          gettext("Answer in this thread, and name me first: {$bot}.",
            bot: account.name || gettext("the bot")
          )
    end
  end

  defp forms?(platform) do
    {:ok, module} = Plugins.fetch(:platforms, platform)
    module.info().forms?
  end

  defp asking(heard), do: "ask:" <> short(heard.from.external_id)
  defp short(text), do: text |> People.hash() |> String.slice(0, 16)

  @doc """
  Takes what `heard` says for the words of a button its writer pressed, when it answers the message that asked for
  them or stands in the thread of the card; nil for everything else. No query for a guest, or for what answers
  nothing.
  """
  @spec written(Heard.t()) :: outcome() | nil
  def written(%{from: %{user_id: user_id}, text: text} = heard)
      when is_binary(user_id) and text != "" do
    with at when is_binary(at) <- heard.reply_to || heard.room.thread,
         {asked, word, card} <- asked_at(at, heard) do
      worded(asked, word, card, heard)
    else
      _of_nothing -> nil
    end
  end

  def written(_heard), do: nil

  defp worded(asked, word, %{wait: wait} = card, heard) do
    late? = DateTime.diff(DateTime.utc_now(), asked.inserted_at) > @an_hour

    cond do
      # Their next words in the thread of a card they answered are for the bot.
      wait.state != :open and wait.answered_by_id == heard.from.user_id ->
        nil

      late? and wait.state == :open ->
        told(
          {:late, gettext("I asked that too long ago. Press the button of the card again.")},
          heard
        )

      true ->
        card |> judged(word, heard) |> told(heard)
    end
  end

  # What the bot asked this person here lately, the newest first.
  defp asked_at(at, heard) do
    prefix = asking(heard) <> ":"
    room_id = heard.room.id
    since = DateTime.add(DateTime.utc_now(), -@a_day)

    asked =
      ChannelDelivery
      |> Ash.Query.for_read(:engine_read, %{}, call(heard.site_id))
      |> Ash.Query.filter(
        room_id == ^room_id and string_starts_with(key, ^prefix) and inserted_at > ^since
      )
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(5)
      |> Ash.read!()

    case Enum.find(asked, &(at in &1.message_ids)) do
      nil -> asked |> List.first() |> in_thread(at, heard)
      delivery -> named(delivery, heard)
    end
  end

  defp in_thread(nil, _at, _heard), do: nil

  defp in_thread(delivery, at, heard) do
    with {_asked, _word, card} = found <- named(delivery, heard),
         true <- at in Cards.message_ids(card),
         do: found,
         else: (_another_thread -> nil)
  end

  defp named(%{key: key} = delivery, heard) do
    ["ask", _person, word, card_id, _event] = String.split(key, ":")

    ChannelCard
    |> Ash.Query.for_read(:engine_read, %{}, call(heard.site_id))
    |> Ash.Query.filter(id == ^card_id)
    |> Ash.read_one!()
    |> case do
      nil -> nil
      card -> {delivery, word, loaded(card)}
    end
  end

  defp told({outcome, _sentence} = answer, heard) do
    told = %{site_id: heard.site_id, account_id: heard.account_id, outcome: outcome}
    :telemetry.execute(@card, %{count: 1}, told)
    answer
  end

  defp call(site_id), do: [tenant: site_id, context: @engine]
end
