# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Cards do
  @moduledoc """
  A decision card in a chat (#22, "Answer a card from a chat"): it is put in every room that shows the
  cards of the site (`MishkaAutomation.ChannelRoom`, `cards?`), a linked person answers it there with a
  button, and once it ended, wherever, the message says how and has no buttons any more.

  ## Which cards, and which have buttons

  | Card | In the room |
  |---|---|
  | an approval, a public change, an outside action | with Approve and Reject |
  | a risky action, one with a risk class, a card with fields to fill in, a request for a higher level or a higher cap, an agent's call through the MCP hub, an extension's | with a link to the admin alone |
  | a sandbox try's, a note that asks to be shared, an alert's own | not at all |

  A room or an account whose rule says "Only in the admin" (`MishkaAutomation.Channels.Rules`) shows
  each with the link alone.

  ## A press

  It counts only when all of this holds, asked in this order:

    1. its code is of a card that was put in this room of this account, and it was pressed on the
       message of that card;
    2. who pressed it is linked (`MishkaAutomation.Channels.People`), and the rule lets linked people
       answer;
    3. the card may be answered with a button, asked again of the card as it is now;
    4. the answer itself is taken: it is the wait's own `:answer` as that person, so the rights, the
       lock and the "answered once" of the admin hold here too.

  Anything else is a short refusal to whoever pressed, and changes nothing. A card is answered once
  however often its button is pressed.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :card]` for each press, with `:count`, and `:site_id`,
      `:account_id` and `:outcome`: `:answered`, `:guest`, `:not_theirs`, `:admin_only`, `:refused` or
      `:unknown`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelCard, ChannelDelivery, ChannelRoom, Channels, Scope}
  alias MishkaAutomation.Channels.{Accounts, People, Rules}
  alias MishkaAutomation.Decisions.Notices
  alias MishkaCmsCore.Localized

  @card [:mishka_cms, :automation_channel, :card]
  @engine %{private: %{ash_oban?: true}}
  @never_here [:alert, :share]
  @steps [:step, :level_gate, :review]
  @answered_here ~w(approval pub out)
  @most_of_the_body 900

  @doc "The telemetry event of a press, see the moduledoc."
  @spec card_event() :: [atom()]
  def card_event, do: @card

  ## A card that waits

  @doc "Puts the card `wait` in each room of its site that shows them. One query when none does."
  @spec asked(MishkaAutomation.Wait.t()) :: :ok
  def asked(%{purpose: purpose}) when purpose in @never_here, do: :ok
  def asked(%{decision: %{"sandbox_for" => id}}) when is_binary(id), do: :ok

  def asked(wait) do
    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, call(wait.site_id))
    |> Ash.Query.filter(cards? and is_nil(out_at) and account.state in [:connected, :paused])
    |> Ash.read!()
    |> Ash.load!(:account, tenant: wait.site_id, authorize?: false)
    |> Enum.each(&put(&1, wait))
  end

  defp put(room, wait) do
    {code, hash} = People.new_code()
    attrs = %{wait_id: wait.id, room_id: room.id, code_hash: hash}

    card =
      ChannelCard
      |> Ash.Changeset.for_create(:put, attrs, call(wait.site_id))
      |> Ash.create!()

    message = %{text: words(wait), buttons: buttons(wait, code, answers?(room, wait))}
    Channels.deliver(wait.site_id, room.id, message, ChannelCard.delivery_key(card))
  end

  defp answers?(%{account: account}, wait),
    do: Rules.of(account).answer == "linked" and by_button?(wait)

  @doc "Whether a card may be answered with a button at all, see the moduledoc."
  @spec by_button?(MishkaAutomation.Wait.t()) :: boolean()
  def by_button?(%{purpose: purpose, card_class: class, risk_class: nil, decision: decision})
      when purpose in @steps and class in @answered_here,
      do: decision["form"] in [nil, %{}, []]

  def by_button?(_card), do: false

  defp buttons(wait, code, true) do
    [
      %{label: gettext("Approve"), action: "c:#{code}:yes", tone: :yes},
      %{label: gettext("Reject"), action: "c:#{code}:no", tone: :no}
      | open(wait)
    ]
  end

  defp buttons(wait, _code, false), do: open(wait)

  defp open(wait) do
    case Accounts.page_url(wait.site_id, Notices.card_path(wait)) do
      nil -> []
      url -> [%{label: gettext("Open it in the admin"), url: url}]
    end
  end

  defp words(%{decision: decision} = wait) do
    [
      "**#{wait.title || gettext("A decision")}**",
      decision["subject"],
      shortened(decision["body"]),
      from(decision),
      if(!by_button?(wait), do: gettext("This one is answered in the admin only."))
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
    |> Localized.unmark()
  end

  defp shortened(text) when is_binary(text) and byte_size(text) > @most_of_the_body,
    do: String.slice(text, 0, @most_of_the_body) <> "…"

  defp shortened(text) when is_binary(text), do: text
  defp shortened(_no_text), do: nil

  defp from(%{"workflow_name" => name, "run_number" => number}) when is_binary(name),
    do: gettext("From {$workflow}, run {$number}", workflow: name, number: to_string(number))

  defp from(_no_run), do: nil

  ## A button that was pressed

  @doc """
  Answers the card the pressed button of `heard` is of, and says to whoever pressed how it went, or
  nil when the button is of no card.
  """
  @spec pressed(MishkaAutomation.Channels.Heard.t()) :: {atom(), String.t()} | nil
  def pressed(%{press: %{action: "c:" <> rest}} = heard) do
    case String.split(rest, ":") do
      [code, word] when word in ["yes", "no"] ->
        {outcome, sentence} = code |> found(heard) |> answered(word, heard)
        told = %{site_id: heard.site_id, account_id: heard.account_id, outcome: outcome}
        :telemetry.execute(@card, %{count: 1}, told)
        {outcome, sentence}

      _of_another ->
        nil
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
      |> Ash.load!([:wait, room: :account], tenant: heard.site_id, authorize?: false)

    if card && heard.press.message_id in message_ids(card), do: card
  end

  defp message_ids(card) do
    case delivery(card) do
      nil -> []
      delivery -> delivery.message_ids
    end
  end

  defp delivery(card) do
    key = ChannelCard.delivery_key(card)

    ChannelDelivery
    |> Ash.Query.for_read(:engine_read, %{}, call(card.site_id))
    |> Ash.Query.filter(room_id == ^card.room_id and key == ^key)
    |> Ash.read_one!()
  end

  defp answered(nil, _word, _heard),
    do: {:unknown, gettext("This button does not work any more.")}

  defp answered(card, word, heard) do
    person = People.person(heard.from.user_id, heard.site_id)

    cond do
      is_nil(person) ->
        {:guest,
         gettext("You cannot answer this: your account of the site is not linked to this chat.")}

      not answers?(card.room, card.wait) ->
        {:admin_only, gettext("This one is answered in the admin only.")}

      true ->
        answer(card.wait, word, person)
    end
  end

  defp answer(wait, word, person) do
    case Scope.update(wait, :answer, %{answer: given(word)}, person) do
      {:ok, _answered} when word == "yes" -> {:answered, gettext("Approved.")}
      {:ok, _answered} -> {:answered, gettext("Rejected.")}
      {:error, %Ash.Error.Forbidden{}} -> {:not_theirs, gettext("You cannot answer this.")}
      {:error, refused} -> {:refused, why(refused)}
    end
  end

  defp given("yes"), do: %{"answer" => "approved"}
  defp given("no"), do: %{"answer" => "rejected", "note" => gettext("Rejected in a chat.")}

  defp why(%{errors: [%{message: message} | _more]}) when is_binary(message),
    do: Localized.unmark(message)

  defp why(_refused), do: gettext("You cannot answer this.")

  ## A card that ended

  @doc """
  Says on each message of the card `wait` how it ended and takes its buttons away, or, when its
  answer was taken back, that it waits again. It is answered in the admin then.
  """
  @spec moved(MishkaAutomation.Wait.t()) :: :ok
  def moved(%{purpose: purpose}) when purpose in @never_here, do: :ok

  def moved(wait) do
    ChannelCard
    |> Ash.Query.for_read(:engine_read, %{}, call(wait.site_id))
    |> Ash.Query.filter(wait_id == ^wait.id)
    |> Ash.read!()
    |> Enum.each(&change(&1, wait))
  end

  defp change(card, wait) do
    text = words(wait) <> "\n\n" <> how(wait)
    buttons = if wait.state == :open, do: open(wait), else: []
    key = ChannelCard.delivery_key(card)
    new = "#{key}:#{wait.state}:#{moment(wait)}"
    Channels.change(card.site_id, card.room_id, key, %{text: text, buttons: buttons}, new)
  end

  # One change for one end of the card, and one for each time it waits again.
  defp moment(%{answered_at: %DateTime{} = at}), do: DateTime.to_unix(at, :microsecond)
  defp moment(%{state: :open}), do: System.system_time(:microsecond)
  defp moment(_expired_or_closed), do: 0

  defp how(%{state: :open}),
    do: "**" <> gettext("Its answer was taken back, so it waits again, in the admin.") <> "**"

  defp how(%{state: :answered} = wait) do
    text =
      gettext("{$answer} by {$name}, {$at}", answer: word(wait), name: by(wait), at: at(wait))

    "**" <> Localized.unmark(text) <> "**"
  end

  defp how(%{state: :expired}), do: "**" <> gettext("Nobody answered in time.") <> "**"
  defp how(_closed), do: "**" <> gettext("It is not asked any more.") <> "**"

  defp word(%{answer: %{"answer" => "approved"}}), do: gettext("Approved")
  defp word(%{answer: %{"answer" => "rejected"}}), do: gettext("Rejected")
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
      at |> DateTime.shift_zone!(MishkaAutomation.Run.List.zone(site_id)) |> Localized.datetime()

  defp call(site_id), do: [tenant: site_id, context: @engine]
end
