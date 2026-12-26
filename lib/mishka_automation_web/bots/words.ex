# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Words do
  @moduledoc "How the pages say the state of a bot of a team and of an item of a mailbox (#38, #58, #59)."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Signals
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Design
  alias MishkaCmsCore.Localized

  @doc "The pill of a bot's state."
  @spec state(atom()) :: map()
  def state(:awake),
    do: :ok |> Design.tone() |> Map.merge(%{label: gettext("Awake"), pulse: "mk-pulse-g"})

  def state(:asleep), do: entry(:mute, gettext("Asleep"))
  def state(:paused), do: entry(:warn, gettext("Paused"))
  def state(:held), do: entry(:warn, gettext("Its team is held"))
  def state(:archived), do: entry(:mute, gettext("Archived"))

  @doc "The pill of where a team stands (`MishkaAutomation.Bots.Page.team_state/1`)."
  @spec team(atom()) :: map()
  def team(:on_duty), do: entry(:ok, gettext("On duty"))
  def team(:held), do: entry(:warn, gettext("Held"))
  def team(:new), do: entry(:info, gettext("New"))
  def team(:archived), do: entry(:mute, gettext("Archived"))

  @doc "The name of a folder of a team's mailbox."
  @spec folder(String.t()) :: String.t()
  def folder("inbox"), do: gettext("Inbox")
  def folder("working"), do: gettext("Working on")
  def folder("person"), do: gettext("Waits for a person")
  def folder("later"), do: gettext("Comes back later")
  def folder("done"), do: gettext("Done today")
  def folder("sent"), do: gettext("Sent")

  @doc "The pill of an item: it waits, the bot is on it, it answered, or it could not."
  @spec item(map()) :: map()
  def item(%{state: :waiting, put_off_by: :person}),
    do: entry(:mute, gettext("Comes back later"))

  def item(%{state: :waiting, put_off_by: :budget}),
    do: entry(:warn, gettext("Waits for its budget"))

  def item(%{state: :waiting, put_off_by: :quiet}),
    do: entry(:mute, gettext("Waits for the quiet hours to end"))

  def item(%{state: :waiting, not_before: %DateTime{}}),
    do: entry(:warn, gettext("Waits for tomorrow"))

  def item(%{state: :parts}), do: entry(:info, gettext("Waits for its parts"))

  def item(%{state: :person}), do: entry(:warn, gettext("Waits for a person"))
  def item(%{state: :draft}), do: entry(:warn, gettext("Reply ready"))
  def item(%{state: :closed}), do: entry(:mute, gettext("Closed"))

  def item(%{state: :waiting}), do: entry(:mute, gettext("Waits"))

  def item(%{state: :taken, asks: true}), do: entry(:warn, gettext("Waits for a person"))

  def item(%{state: :taken}),
    do:
      :info
      |> Design.tone()
      |> Map.merge(%{label: gettext("It works on it"), pulse: "mk-pulse-i"})

  def item(%{state: :answered, undelivered: true}), do: entry(:bad, gettext("Not delivered"))
  def item(%{state: :answered}), do: entry(:ok, gettext("Answered"))
  def item(%{state: :failed}), do: entry(:bad, gettext("No answer"))

  defp entry(tone, label), do: tone |> Design.tone() |> Map.put(:label, label)

  @doc "What an item is."
  @spec kind(map()) :: String.t()
  def kind(%{kind: :question}), do: gettext("Question")
  def kind(%{kind: :rule}), do: gettext("Rule")
  def kind(%{kind: :handoff}), do: gettext("Handoff")
  def kind(_item), do: gettext("Work")

  @doc "Who holds an item, and where it came from."
  @spec held(map()) :: String.t()
  def held(%{kind: :handoff, bot_name: bot}),
    do: gettext("held by {$bot} · inside the team", bot: bot)

  def held(%{event_key: key, bot_name: bot}) when is_binary(key),
    do: gettext("held by {$bot} · from a chat", bot: bot)

  def held(%{bot_name: bot}), do: gettext("held by {$bot}", bot: bot)

  @doc "What a bot holds, for a row."
  @spec holds(non_neg_integer()) :: String.t()
  def holds(0), do: gettext("nothing")

  def holds(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 item}}\n* {{{$count} items}}",
        count: count
      )

  @doc "What `bot` is in `team`, or on its own without one."
  @spec role(map(), map() | nil) :: map()
  def role(_bot, nil), do: entry(:mute, gettext("On its own"))
  def role(%{id: id}, %{lead_id: id}), do: entry(:info, gettext("Lead"))
  def role(_bot, _team), do: entry(:mute, gettext("Member"))

  @doc "`role/2` with the name of its team, for its own page."
  @spec place(map()) :: map()
  def place(%{team: nil}), do: entry(:mute, gettext("Works alone"))

  def place(%{id: id, team: %{lead_id: id, name: name}}),
    do: entry(:info, gettext("Lead of {$team}", team: name))

  def place(%{team: %{name: name}}), do: entry(:mute, gettext("Member of {$team}", team: name))

  @doc "The project what a team spends counts in."
  @spec project(map()) :: String.t()
  def project(%{project: %{name: name}}), do: name
  def project(_the_first), do: gettext("The site's first project")

  @doc "How many bots a team has."
  @spec bots(non_neg_integer()) :: String.t()
  def bots(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 bot}}\n* {{{$count} bots}}",
        count: count
      )

  @doc "What a wake or a month cost."
  @spec cost(Decimal.t() | nil) :: String.t()
  def cost(nil), do: "-"
  def cost(cost), do: Words.cost(cost, 0)

  @doc "What people did with an item, of a line of its trail."
  @spec did(map()) :: String.t()
  def did(%{"did" => "answer"}), do: gettext("answered in its place")
  def did(%{"did" => "give"}), do: gettext("gave it to another bot")

  def did(%{"did" => "send_on", "from" => name}),
    do: gettext("sent it on from {$team}", team: name)

  def did(%{"did" => "send_on"}), do: gettext("sent it on to this team")
  def did(%{"did" => "later"}), do: gettext("had it come back later")
  def did(%{"did" => "close"}), do: gettext("closed it")
  def did(%{"did" => "send"}), do: gettext("sent the reply")
  def did(%{"did" => "reword"}), do: gettext("changed the reply")
  def did(%{"did" => "drop"}), do: gettext("dropped the reply")
  def did(%{"did" => "reopen"}), do: gettext("opened it again")
  def did(%{"did" => "hand_on"}), do: gettext("handed parts of it on")
  def did(%{"did" => "stuck"}), do: gettext("woke three times for it and found no answer")

  @doc "Why an item stands as it does, or has no answer; nil when there is nothing to say."
  @spec note(map()) :: String.t() | nil
  def note(%{note: note}) when is_binary(note), do: Gettext.gettext(MishkaCmsCore.Gettext, note)

  def note(%{state: :draft}),
    do:
      gettext(
        "The bots may not post here by themselves. The reply waits until a person sends it or drops it."
      )

  def note(%{state: :person}),
    do: gettext("A person has this talk, so the bot is silent in it until it is given back.")

  def note(%{state: :waiting, put_off_by: :budget}),
    do: gettext("A budget it counts against is spent. It goes on when that has room again.")

  def note(%{state: :parts}),
    do: gettext("It handed parts of it to others of its team, and answers once they are back.")

  def note(%{state: :waiting, put_off_by: :quiet, not_before: %DateTime{} = at}),
    do:
      gettext("Its team has quiet hours until {$when}. A person still wakes it.",
        when: Localized.datetime(at, :yMMMdjm)
      )

  def note(%{state: :waiting, put_off_by: :person, not_before: %DateTime{} = at}),
    do: gettext("It comes back {$when}.", when: Localized.datetime(at, :yMMMdjm))

  def note(%{state: :waiting, not_before: %DateTime{}}),
    do: gettext("The bot used its wakes of today. It reads this tomorrow.")

  def note(%{state: :waiting, wake: false}),
    do: gettext("It reads this when something else wakes it.")

  def note(_item), do: nil

  @doc "Who wrote an item (`from_name`), as `reader` reads it."
  @spec writer(map(), map()) :: String.t()
  def writer(%{kind: :handoff, hander_name: name}, _reader) when is_binary(name), do: name

  def writer(%{guest_name: name}, _reader) when is_binary(name) and name != "",
    do: gettext("{$name}, a guest", name: name)

  def writer(%{guest: guest}, _reader) when is_binary(guest), do: gettext("A guest")

  def writer(%{from_id: nil} = item, _reader) do
    case Signals.named(item) do
      nil -> gettext("The site")
      name -> gettext("The signal {$name}", name: name)
    end
  end

  def writer(%{from_id: id}, %{id: id}), do: gettext("You")
  def writer(%{from_name: name}, _reader) when is_binary(name), do: name
  def writer(_item, _reader), do: gettext("A person")

  @doc "Where a part of an item stands in its team, for its bot's mailbox; nil for an item that is no part."
  @spec depth(map(), map() | nil) :: String.t() | nil
  def depth(%{through: [_one | _more] = through}, %{depth: most}),
    do: gettext("Inside the team · depth {$depth} of {$most}", depth: length(through), most: most)

  def depth(_item, _team), do: nil

  @doc "Who answers for a bot or a team (`owner_name`)."
  @spec owner(map()) :: String.t()
  def owner(%{owner_name: name}) when is_binary(name), do: name
  def owner(_bot), do: gettext("Nobody")
end
