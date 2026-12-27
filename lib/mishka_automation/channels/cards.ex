# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Cards do
  @moduledoc """
  A decision card in a chat (#22, ADR 0096). It arrives in two ways, and once it ended or changed, wherever, its
  message says so:

    * in every room that shows the cards of the site (`MishkaAutomation.ChannelRoom`, `cards?`), for whoever is
      there and may answer it;
    * in the own chat of each person it asks, once they linked their account and wrote to the bot alone
      (`MishkaAutomation.ChannelIdentity`, `direct_room`). Only they answer it there.

  What it says is `MishkaAutomation.Channels.CardWords`, which buttons it has is
  `MishkaAutomation.Channels.CardButtons`, and what a press does is `MishkaAutomation.Channels.CardPress`.

  The card of a call through the MCP hub is about a record, so only the own chat of the person it acts as, or was
  given to, says the record's words (`MishkaAutomation.Decisions.Notices.whole_for?/2`) and which key or sign-in asks
  (`MishkaAutomation.Decisions.Notices.whole_title/1`). Any other chat says that an agent asks, and about what kind of record
  (`MishkaAutomation.Resources.Preparations.Veiled.for_anyone/1`). One about something only the person it acts as
  may read, such as a note in their own notebook, is in no other chat at all
  (`MishkaAutomation.Decisions.Audience.own?/1`).

  A sandbox try's card, a note that asks to be shared and an alert's own are in no chat. A room or an account whose
  rule says "Only in the admin" (`MishkaAutomation.Channels.Rules`) shows each with the link to the admin alone.

  ## Who gets it in their own chat

  Whom the bell tells (`MishkaAutomation.Decisions.Notices`), while all of these are on: "Chat" among where the
  site sends its cards, the workflow's own switch (`cards_in_chat`), and the person's
  (`MishkaAutomation.Decisions.Settings.chat_pref/0`, or `/cards off` in the chat). A person with more than one
  such chat gets it in the one they wrote in last. A site where nobody is linked pays one query for a card.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelCard, ChannelDelivery, ChannelIdentity, ChannelRoom, Channels}
  alias MishkaAutomation.Channels.{Accounts, CardButtons, CardWords, People, Rules}
  alias MishkaAutomation.Decisions.{Audience, Card, Notices, Settings}
  alias MishkaAutomation.Resources.Preparations.Veiled
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaCmsCore.{Localized, Notify}

  @engine %{private: %{ash_oban?: true}}
  @never_here [:alert, :share]
  @on [:connected, :paused]

  ## A card that waits

  @doc "Puts the card `wait` in each room of its site that shows them. One query when none does."
  @spec asked(MishkaAutomation.Wait.t()) :: :ok
  def asked(wait) do
    if here?(wait), do: wait |> rooms_for() |> Enum.each(&put(&1, wait, nil))
    :ok
  end

  # The rooms that show cards and have not got this one.
  defp rooms_for(wait) do
    with [_one | _more] = rooms <- showing(wait.site_id),
         false <- Audience.own?(wait) do
      had = MapSet.new(of(wait), & &1.room_id)
      Enum.reject(rooms, &(&1.id in had))
    else
      _no_room_or_one_persons_own -> []
    end
  end

  defp showing(site_id) do
    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(cards? and is_nil(out_at) and account.state in @on)
    |> Ash.read!()
    |> Ash.load!(:account, tenant: site_id, authorize?: false)
  end

  defp here?(%{purpose: purpose}) when purpose in @never_here, do: false
  defp here?(%{decision: %{"sandbox_for" => id}}) when is_binary(id), do: false
  defp here?(_card), do: true

  # A card about something only the person it acts as may read is in their own chat alone, not even
  # veiled in another; `person_id` is nil for a room.
  defp reaches?(_person_id, _wait, false = _own?), do: true

  defp reaches?(person_id, %{decision: decision}, true),
    do: is_binary(person_id) and person_id == decision["acts_as"]

  @doc """
  Puts the card `wait` in the own chat of each person who has to hear of it, `what` being why: it is asked
  (`:asked`), was given to them (`:given`), or waited too long (`:reminded`). Where the card is there already, one
  line under it says so. A site that sends no card to chats, or where nobody is linked, pays one query at most.
  """
  @spec to_people(MishkaAutomation.Wait.t(), :asked | :given | :reminded) :: :ok
  def to_people(wait, what) do
    if own_chats?(wait) do
      pref = Notify.user_setting_key(Settings.chat_pref())
      people = Notices.people(wait, what)
      own? = Audience.own?(wait)

      ids =
        for %{id: id} <- people,
            reaches?(id, wait, own?),
            MishkaCmsCore.Settings.get_user(pref, id, true),
            do: id

      put_all(wait, chats(wait.site_id, ids), once_more(what))
    end

    :ok
  end

  defp own_chats?(wait) do
    here?(wait) and "chat" in Settings.get(wait.site_id).channels and
      wait.site_id |> own_chats() |> Ash.exists?() and of_its_workflow?(wait)
  end

  defp own_chats(site_id) do
    ChannelIdentity
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(
      not is_nil(direct_room_id) and is_nil(direct_room.out_at) and account.state in @on
    )
  end

  defp of_its_workflow?(%{run_id: nil}), do: true

  defp of_its_workflow?(%{run_id: run_id, site_id: site_id}),
    do:
      MishkaAutomation.Run
      |> Ash.Query.filter(id == ^run_id and workflow.cards_in_chat)
      |> Ash.exists?(tenant: site_id, authorize?: false)

  defp put_all(_wait, [], _again), do: :ok

  defp put_all(wait, chats, again) do
    had = Map.new(of(wait), &{&1.room_id, &1})

    Enum.each(chats, fn {user_id, %{id: room_id} = room} ->
      case had do
        %{^room_id => card} -> say_again(card, again)
        _none -> put(room, wait, user_id)
      end
    end)
  end

  # One chat for each person: where they wrote last.
  defp chats(_site_id, []), do: []

  defp chats(site_id, ids) do
    site_id
    |> own_chats()
    |> Ash.Query.filter(user_id in ^ids)
    |> Ash.read!()
    |> Ash.load!([direct_room: :account], tenant: site_id, authorize?: false)
    |> Enum.sort_by(& &1.direct_room.seen_at, {:desc, DateTime})
    |> Enum.uniq_by(& &1.user_id)
    |> Enum.map(&{&1.user_id, &1.direct_room})
  end

  defp once_more(:asked), do: nil
  defp once_more(:given), do: gettext("This card was given to you.")
  defp once_more(:reminded), do: gettext("This card still waits for you.")

  defp say_again(_card, nil), do: :ok

  defp say_again(card, sentence) do
    key = ChannelCard.delivery_key(card)
    message = %{text: Localized.unmark(sentence), reply_to: card |> message_ids() |> List.last()}

    Channels.deliver(
      card.site_id,
      card.room_id,
      message,
      "#{key}:more:#{System.system_time(:microsecond)}"
    )
  end

  defp put(room, wait, person_id) do
    {code, hash} = People.new_code()

    attrs = %{
      wait_id: wait.id,
      room_id: room.id,
      code_hash: hash,
      person_id: person_id,
      version: version(wait)
    }

    card =
      ChannelCard
      |> Ash.Changeset.for_create(:put, attrs, call(wait.site_id))
      |> Ash.create!()

    Channels.deliver(
      wait.site_id,
      room.id,
      message(wait, person_id, code, choices(room, wait)),
      ChannelCard.delivery_key(card)
    )
  end

  @doc """
  What the message of the card `wait` shows of it, as one number (`MishkaAutomationWeb.Decisions.Press.version/1`),
  the same for a card that was made just now and for one that was read.
  """
  @spec version(MishkaAutomation.Wait.t()) :: non_neg_integer()
  def version(%{decision: decision} = wait),
    do: Press.version(%{wait | decision: decision |> JSON.encode!() |> JSON.decode!()})

  @doc "The buttons the card `wait` has in `room`, its account loaded: none where the admin alone answers."
  @spec choices(ChannelRoom.t(), MishkaAutomation.Wait.t()) :: [CardButtons.choice()]
  def choices(%{account: account}, wait),
    do: if(Rules.of(account).answer == "linked", do: CardButtons.choices(wait), else: [])

  # What the card says to the person whose own chat it is, or in a room, where `person_id` is nil.
  defp words(wait, person_id, last) do
    case Notices.whole_for?(wait, person_id) do
      true -> CardWords.text(wait, last)
      false -> wait |> Veiled.for_anyone() |> CardWords.text(last)
    end
  end

  defp message(wait, person_id, code, choices, last \\ []) do
    only = if choices == [], do: [admin_only()], else: []

    %{
      text: words(wait, person_id, only ++ last),
      buttons: Enum.map(choices, &button(&1, code)) ++ open(wait)
    }
  end

  @doc "The sentence for a card that no chat answers."
  @spec admin_only() :: String.t()
  def admin_only, do: gettext("This one is answered in the admin only.")

  defp button(choice, code),
    do: choice |> Map.take([:label, :tone, :asks]) |> Map.put(:action, "c:#{code}:#{choice.word}")

  defp open(wait) do
    case Accounts.page_url(wait.site_id, Notices.card_path(wait)) do
      nil -> []
      url -> [%{label: gettext("Open it in the admin"), url: url}]
    end
  end

  ## A card that ended, or is not what it was

  @doc """
  Says on each message of the card `wait` how it ended and takes its buttons away, or, when its
  answer was taken back, that it waits again. It is answered in the admin then.
  """
  @spec moved(MishkaAutomation.Wait.t()) :: :ok
  def moved(wait) do
    if here?(wait) do
      {still, gone} = wait |> of() |> still_theirs(wait)
      Enum.each(still, &change(&1, wait))
      Enum.each(gone, &left(&1, wait))
    end

    :ok
  end

  @doc """
  Writes the waiting card `wait` anew where what it asks is not what its message shows any more. Its buttons are
  new too, so one of the old ones answers nothing.
  """
  @spec changed(MishkaAutomation.Wait.t()) :: :ok
  def changed(wait) do
    version = version(wait)

    if here?(wait) do
      {still, gone} =
        wait |> of() |> Enum.reject(&(&1.version == version)) |> still_theirs(wait)

      Enum.each(still, &again(&1, wait))
      Enum.each(gone, &left(&1, wait))
    end

    :ok
  end

  # What a card says now is for a room that still shows them, and for a person who is still linked there.
  defp still_theirs([], _wait), do: {[], []}

  defp still_theirs(cards, %{site_id: site_id} = wait) do
    cards = Ash.load!(cards, [room: :account], tenant: site_id, authorize?: false)
    rooms = for %{person_id: id, room_id: room_id} when is_binary(id) <- cards, do: room_id

    linked =
      ChannelIdentity
      |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
      |> Ash.Query.filter(direct_room_id in ^rooms)
      |> Ash.Query.select([:user_id, :direct_room_id])
      |> Ash.read!()
      |> MapSet.new(&{&1.user_id, &1.direct_room_id})

    own? = Audience.own?(wait)

    Enum.split_with(cards, fn %{person_id: id, room: room} ->
      reaches?(id, wait, own?) and if(id, do: {id, room.id} in linked, else: room.cards?)
    end)
  end

  defp left(card, wait) do
    message = %{text: gettext("This card is in the admin alone now."), buttons: []}
    key = ChannelCard.delivery_key(card)
    Channels.change(card.site_id, card.room_id, key, message, "#{key}:left:#{moment(wait)}")
  end

  @doc "Writes `card`, its room and account loaded, as `wait` is now, with new buttons."
  @spec again(ChannelCard.t(), MishkaAutomation.Wait.t()) :: :ok
  def again(card, wait) do
    {code, hash} = People.new_code()
    version = version(wait)

    card
    |> Ash.Changeset.for_update(:shown, %{version: version, code_hash: hash}, call(card.site_id))
    |> Ash.update!()

    last = ["**" <> gettext("It changed. This is how it is now.") <> "**"]
    key = ChannelCard.delivery_key(card)
    message = message(wait, card.person_id, code, choices(card.room, wait), last)
    Channels.change(card.site_id, card.room_id, key, message, "#{key}:#{version}")
    :ok
  end

  defp of(wait) do
    ChannelCard
    |> Ash.Query.for_read(:engine_read, %{}, call(wait.site_id))
    |> Ash.Query.filter(wait_id == ^wait.id)
    |> Ash.read!()
  end

  defp change(card, wait) do
    text = words(wait, card.person_id, ["", "**" <> how(wait) <> "**"])
    buttons = if wait.state == :open, do: open(wait), else: []
    key = ChannelCard.delivery_key(card)
    new = "#{key}:#{wait.state}:#{moment(wait)}"
    Channels.change(card.site_id, card.room_id, key, %{text: text, buttons: buttons}, new)
  end

  # One change for one end of the card, and one for each time it waits again.
  defp moment(%{answered_at: %DateTime{} = at}), do: DateTime.to_unix(at, :microsecond)
  defp moment(%{state: :open}), do: System.system_time(:microsecond)
  defp moment(_expired_or_closed), do: 0

  @doc "How the card `wait` ended, or that it waits again, in one sentence."
  @spec how(MishkaAutomation.Wait.t()) :: String.t()
  def how(%{state: :open}),
    do: gettext("Its answer was taken back, so it waits again, in the admin.")

  def how(%{state: :answered} = wait) do
    gettext("{$answer} by {$name}, {$at}", answer: word(wait), name: by(wait), at: at(wait))
    |> Localized.unmark()
  end

  def how(%{state: :expired}), do: gettext("Nobody answered in time.")

  # The key or sign-in of the agent that asked is no more.
  def how(%{state: :cancelled, decision: %{"gone" => %{"key" => _how}}} = wait),
    do: Card.gone_text(wait) <> "."

  def how(_closed), do: gettext("It is not asked any more.")

  defp word(%{answer: %{"answer" => "approved"}}), do: gettext("Approved")
  defp word(%{answer: %{"answer" => "rejected"}}), do: gettext("Rejected")
  defp word(%{answer: %{"answer" => "changes"}}), do: gettext("Sent back for changes")
  defp word(_another), do: gettext("Answered")

  defp by(%{answered_by_id: nil}), do: gettext("Automation")

  defp by(%{answered_by_id: id, site_id: site_id}) do
    case People.person(id, site_id) do
      %{site_id: nil} -> MishkaAutomation.People.a_master()
      %{} = person -> MishkaAutomation.People.display(person)
      nil -> gettext("Somebody")
    end
  end

  defp at(%{answered_at: at, site_id: site_id}),
    do:
      at
      |> DateTime.shift_zone!(MishkaAutomation.Run.List.zone(site_id))
      |> Localized.datetime(:yMMMdjm)

  @doc "The ids the platform gave the message of `card`, none before it arrived."
  @spec message_ids(ChannelCard.t()) :: [String.t()]
  def message_ids(card) do
    key = ChannelCard.delivery_key(card)

    ChannelDelivery
    |> Ash.Query.for_read(:engine_read, %{}, call(card.site_id))
    |> Ash.Query.filter(room_id == ^card.room_id and key == ^key)
    |> Ash.Query.select([:message_ids])
    |> Ash.read_one!()
    |> case do
      nil -> []
      delivery -> delivery.message_ids
    end
  end

  defp call(site_id), do: [tenant: site_id, context: @engine]
end
