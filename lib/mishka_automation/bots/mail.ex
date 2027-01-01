# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Mail do
  @moduledoc """
  The mailbox of a bot and of a team (#58, #59): how something reaches a bot, and what a person does with an
  item (`MishkaAutomation.BotItem`).

  ## What reaches a bot

  A person writes with `MishkaAutomation.say_to_bot/2`. A chat, a schedule or a signal writes with `hear/2`, and
  nothing else wakes a bot (ADR 0057). `hear/2` takes:

  | Field | |
  |---|---|
  | `bot_id`, `text` | the bot, and what was said |
  | `kind` | `:question` (else `:work`) |
  | `talk` | the talk it belongs to, one writer with one bot; without one, the person's own |
  | `room` | the room of the chat, for its cap |
  | `guest`, `guest_name` | who wrote it, by the chat's own id, when they have no account of the site |
  | `from_id` | the person of the site who wrote it, when their account is linked |
  | `wake_key` | the reason, so the same one twice is one wake |
  | `chain` | its place in a chain of workflows and bots that start each other |
  | `touched` | the marks of words from outside it came with, but a chat's own (`MishkaAutomation.Guard.Words`) |
  | `asks_first` | whether the answer waits until a person sends it |
  | `event_key`, `thread`, `message_id` | which message of a chat it was, and where its answer goes (`MishkaAutomation.Bots.Chat`) |

  What the bot has to say about it is `reply/1` once the item ended: its answer, or the one fixed
  sentence of the cap it met. That sentence costs no model call, and a guest hears it once a day.

  ## Reply ready

  Where the bots may not write by themselves (`asks_first`), an answer waits as a draft, and who answers for the
  bot is told (`ready/1`): a person sends it, changes it or drops it. Only a sent one is a `reply/1`.

  ## A person in its place

  "Answer in its place" on the admin and "Talk to a person" in a chat (`wants_person/1`) take a talk
  over (`MishkaAutomation.BotTalk`). The bot is then silent in it: a wake that goes for it is stopped, and what
  comes waits for the person, until the talk is given back (`back/1`) or a day passed with no message.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, BotItem, BotTalk, BotTeam, People, Run}
  alias MishkaAutomation.Bots.{Chat, Wakes}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Notify

  require Ash.Query

  @may %{
    answer: [:waiting, :taken, :parts, :person, :draft, :failed],
    give: [:waiting, :taken, :parts, :person, :draft, :failed],
    send_on: [:waiting, :taken, :parts, :person, :draft, :failed],
    later: [:waiting, :taken, :parts, :person],
    close: [:waiting, :taken, :parts, :person],
    send: [:draft],
    reword: [:draft],
    drop: [:draft],
    reopen: [:answered, :failed, :closed]
  }

  ## What reaches a bot

  @doc "Puts what a chat, a schedule or a signal said in the mailbox of a bot of `site_id`."
  @spec hear(String.t(), map()) :: {:ok, BotItem.t()} | {:error, term()}
  def hear(site_id, said) do
    BotItem
    |> Changeset.for_create(:hear, said, tenant: site_id, authorize?: false)
    |> Ash.create()
  end

  @doc """
  What a chat is told once `item` ended: `{:say, text}`, or `:silent` when a person has the talk or this
  writer heard of this cap today already.
  """
  @spec reply(BotItem.t()) :: {:say, String.t()} | :silent
  def reply(%{state: state, answer: text}) when state == :answered and is_binary(text),
    do: {:say, text}

  def reply(%{state: :failed, limit: nil}),
    do: {:say, gettext("I have no answer to that now. Write to me again later.")}

  def reply(%{state: :failed, limit: limit} = item) do
    case heard_before?(item) do
      true -> :silent
      false -> {:say, limit_said(limit)}
    end
  end

  def reply(_open_or_closed), do: :silent

  defp heard_before?(%{talk: nil}), do: false

  defp heard_before?(item) do
    today = Wakes.today(item.site_id)

    BotItem
    |> Ash.Query.filter(bot_id == ^item.bot_id and talk == ^item.talk and limit == ^item.limit)
    |> Ash.Query.filter(id < ^item.id and ended_at >= ^today)
    |> Ash.exists?(tenant: item.site_id, authorize?: false)
  end

  @doc "The fixed sentence of a cap: `:guest`, `:room`, `:day` or `:busy`."
  @spec limit_said(atom()) :: String.t()
  def limit_said(:guest),
    do: gettext("I answered you as often as I may today. Write to me again tomorrow.")

  def limit_said(:room),
    do: gettext("I answered as often as I may in this room today. Write to me again tomorrow.")

  def limit_said(:day),
    do: gettext("I answered as often as I may today. Write to me again tomorrow.")

  def limit_said(:busy),
    do: gettext("I am busy with other messages. Write to me again in a few minutes.")

  @doc "The team `bot_id` is in, or nil. One query."
  @spec team_of(String.t(), String.t()) :: String.t() | nil
  def team_of(bot_id, site_id) do
    Bot
    |> Ash.Query.filter(id == ^bot_id)
    |> Ash.Query.select([:team_id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> then(&(&1 && &1.team_id))
  end

  @doc "The talk `key` with the bot `bot_id` when a person has it, or nil. One query, none for no key."
  @spec taken_over(String.t(), String.t() | nil, String.t()) :: BotTalk.t() | nil
  def taken_over(_bot_id, nil, _site_id), do: nil

  def taken_over(bot_id, key, site_id) do
    BotTalk
    |> Ash.Query.filter(bot_id == ^bot_id and key == ^key)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "After an item came: in a talk a person has, they are told and its day begins again; a held team that says so tells the writer."
  @spec arrived(BotItem.t()) :: :ok
  def arrived(%{state: :person} = item) do
    talk = taken_over(item.bot_id, item.talk, item.site_id)

    if talk do
      {:ok, _talk} =
        talk
        |> Changeset.for_update(:heard, %{}, tenant: item.site_id, authorize?: false)
        |> Ash.update()

      tell_person(item, talk.by_id)
    end

    :ok
  end

  def arrived(%{kind: :rule}), do: :ok

  def arrived(%{team_id: team_id, from_id: from_id, event_key: key} = item)
      when is_binary(team_id) and (is_binary(from_id) or is_binary(key)) do
    slow? =
      BotTeam
      |> Ash.Query.filter(id == ^team_id and held_mail == :tell and exists(holds, true))
      |> Ash.exists?(tenant: item.site_id, authorize?: false)

    if slow?, do: told_slow(item)
    :ok
  end

  def arrived(_item), do: :ok

  defp told_slow(%{event_key: nil} = item),
    do: tell(item, item.from_id, "automation:bot:slow", slow())

  defp told_slow(item),
    do: Chat.aside(item, gettext("I have your message. An answer takes longer today."), "slow")

  defp slow,
    do:
      {gettext_noop("Your message waits"),
       gettext_noop("The team of \"{$bot}\" is on hold, so an answer takes longer."), :info}

  @doc "Tells who has the talk of `item`, else who answers for its bot, that a reply waits to be sent."
  @spec ready(BotItem.t()) :: :ok
  def ready(item) do
    talk = taken_over(item.bot_id, item.talk, item.site_id)

    tell_person(item, talk && talk.by_id, {
      gettext_noop("A reply waits for you"),
      gettext_noop("\"{$bot}\" has a reply ready. It goes out when you send it."),
      :warn
    })

    :ok
  end

  @doc "Tells who answers for `team`, else for the bot of `item`, that the bot has no answer after three wakes."
  @spec stuck(BotItem.t(), BotTeam.t() | nil) :: :ok
  def stuck(item, team) do
    tell_person(item, team && team.owner_id, {
      gettext_noop("A bot is stuck"),
      gettext_noop(
        "\"{$bot}\" woke three times for an item and has no answer. It waits for you."
      ),
      :warn
    })

    :ok
  end

  defp tell_person(item, person_id), do: tell_person(item, person_id, silent())

  defp tell_person(item, nil, words) do
    case Ash.get!(Bot, item.bot_id, engine(item)).owner_id do
      nil -> :ok
      owner_id -> tell(item, owner_id, "automation:bot:person", words)
    end
  end

  defp tell_person(item, person_id, words),
    do: tell(item, person_id, "automation:bot:person", words)

  defp silent,
    do:
      {gettext_noop("A message waits for you"),
       gettext_noop("\"{$bot}\" is silent in this talk until you give it back."), :warn}

  defp tell(item, person_id, type, {title, body, severity}),
    do: tell(item, person_id, type, {title, body, severity, []})

  defp tell(item, person_id, type, {title, body, severity, words}) do
    bot = Ash.get!(Bot, item.bot_id, engine(item))

    Notify.deliver(
      %{
        type: type,
        title: title,
        body: plain("default", body, [bot: bot.name] ++ words),
        icon: "hero-chat-bubble-left-right",
        severity: severity,
        link: Routes.bot_path(bot.id, "mail"),
        source: "mishka_automation",
        metadata: %{"bot_id" => bot.id, "item_id" => item.id}
      },
      user: person_id,
      site_id: item.site_id
    )
  end

  defp engine(record), do: [tenant: record.site_id, authorize?: false]

  ## What a person does

  @doc "The states an item may be in for a person to do this with it."
  @spec may(atom()) :: [atom()]
  def may(to), do: Map.fetch!(@may, to)

  @doc "A line of an item's trail: when, what, who as the site may read them, and their words."
  @spec line(atom(), map() | nil, String.t() | nil) :: map()
  def line(did, person, words),
    do: %{
      "at" => DateTime.to_iso8601(DateTime.utc_now()),
      "did" => Atom.to_string(did),
      "who" => People.kept(person),
      "words" => words
    }

  @doc "Stops the wake that goes for `item`, if one does, and answers what the item cost with it."
  @spec stopped(BotItem.t(), map() | nil, String.t() | nil) :: Decimal.t() | nil
  def stopped(item, person, why \\ nil)

  def stopped(%{state: :taken, run_id: run_id} = item, person, why) when is_binary(run_id) do
    run = Ash.get!(Run, run_id, [action: :engine_read, load: [:cost]] ++ engine(item))

    if run.state in [:held, :queued, :running, :waiting] do
      run
      |> Changeset.for_update(
        :cancel,
        %{reason: why || gettext("A person took its item over.")},
        [actor: of_site(person)] ++ engine(item)
      )
      # It stops with its item, in one transaction.
      |> Changeset.set_context(%{warn_on_transaction_hooks?: false})
      |> Ash.update!()
    end

    Wakes.sum(item.cost, run.cost)
  end

  def stopped(item, _person, _why), do: item.cost

  defp of_site(%{site_id: nil}), do: nil
  defp of_site(person), do: person

  @doc "Moves an open item to another bot or team, as it waits."
  @spec pass(BotItem.t(), map()) :: {:ok, BotItem.t()} | {:error, term()}
  def pass(item, to), do: write(item, :pass, to)

  ## A person in its place

  @doc "The talk of `item` is `person`'s from now on, and the bot is silent in it."
  @spec take(BotItem.t(), map() | nil) :: :ok
  def take(%{talk: nil}, _person), do: :ok

  def take(item, person) do
    taken(item.bot_id, item.talk, item.site_id, person && person.id)

    BotItem
    |> Ash.Query.filter(bot_id == ^item.bot_id and talk == ^item.talk)
    |> Ash.Query.filter(id != ^item.id and state in [:waiting, :taken, :parts])
    |> Ash.read!(engine(item))
    |> Enum.each(&write!(&1, :to_person, %{cost: stopped(&1, person)}))
  end

  @doc "Somebody in a chat asked for a person: the talk of `item` waits for one, and whoever answers for the bot is told, with the room they wait in."
  @spec wants_person(BotItem.t(), String.t() | nil) :: :ok
  def wants_person(%{talk: key} = item, room \\ nil) when is_binary(key) do
    {:ok, _done} =
      Ash.transact([Bot, BotItem, BotTalk, Run], fn ->
        _bot = Wakes.locked(item)
        take(item, nil)

        item = Ash.reload!(item, engine(item))

        if item.state in [:waiting, :taken, :parts],
          do: write!(item, :to_person, %{cost: stopped(item, nil)})

        :ok
      end)

    # In a talk a person has already they were told as it came.
    if item.state != :person, do: tell_person(item, nil, wanted(room))
    :ok
  end

  defp wanted(nil), do: silent()

  defp wanted(room),
    do:
      {gettext_noop("Somebody asks for a person"),
       gettext_noop(
         "They wait in {$room}. \"{$bot}\" is silent for them until you give the talk back."
       ), :warn, [room: room]}

  defp taken(bot_id, key, site_id, person_id) do
    BotTalk
    |> Changeset.for_create(:take, %{bot_id: bot_id, key: key, by_id: person_id},
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create!()
  end

  @doc "A talk is its bot's again: what still waits for a person in it goes to the bot."
  @spec back(BotTalk.t()) :: :ok
  def back(talk) do
    BotItem
    |> Ash.Query.filter(bot_id == ^talk.bot_id and talk == ^talk.key and state == :person)
    |> Ash.read!(engine(talk))
    |> Enum.each(&write!(&1, :pass, %{}))
  end

  defp write!(item, action, params) do
    {:ok, item} = write(item, action, params)
    item
  end

  defp write(item, action, params) do
    item
    |> Changeset.for_update(action, params, engine(item))
    |> Ash.update()
  end
end
