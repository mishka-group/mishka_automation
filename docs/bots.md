# Bots

A bot has one narrow job, its own limits and a person who answers for it. A team is a few of them with one
mailbox, one budget and a lead. How both are built and why:
[ADR 0057](adr/0057-a-bot-is-an-account-and-a-workflow-nobody-opens.md) and
[ADR 0087](adr/0087-a-team-holds-its-bots-by-rows-and-a-budget.md),
[ADR 0088](adr/0088-a-bots-tools-and-rules-are-rows-and-the-run-holds-them.md) and
[ADR 0089](adr/0089-a-handoff-is-an-item-and-no-run-waits-for-it.md). The chats people reach it from:
[channels.md](channels.md).

## Who does what

| Module | Does |
|---|---|
| `Bot` | the row: who it is, its tools, level and caps; pause, resume, archive, restore |
| `Bots.Account` | its account: made, renamed, opened for its tools, ended |
| `Bots.Body` | the workflow it runs as, published again with each change |
| `BotItem` | one item of its mailbox, from `waiting` over `taken` to `answered` or `failed`; `parts` while others of its team work on parts of it, `person` while a person has its talk, `closed` when it was not the bot's job |
| `BotTool` | a tool of a bot with its policy: runs alone, asks first, never used |
| `BotRule` | a rule a person gave a bot or a team to keep |
| `BotTeam` | a team: its job, its level, its lead, what it does with mail while it is held |
| `BotHold` | one person's hold on a team, with why; lifted ones stay as what happened |
| `BotTalk` | a talk a person took over, until it is given back or 24 hours pass |
| `Bots.Mail` | how something reaches a bot, what it says back, and what a person does with an item |
| `Bots.Teams` | makes and ends a team, and carries its holds to its bots |
| `Bots.Wakes` | begins a wake under the caps, ends an item with its run, tells who must know |
| `Bots.Sources` | keeps of the notes an answer names those its searches found |
| `Bots.Tools` | the tools a bot may be given, and what each needs |
| `Bots.Guests` | what a wake for a guest may read, and that it writes nothing |
| `Bots.Rules` | the rules a wake is told before its message |
| `Bots.Levels` | how a bot and a team go up and down |
| `Bots.Handoffs` | hands parts of an item to others of the team, and wakes its bot once they are back |
| `Bots.Quiet` | when the quiet hours of a team end |
| `Bots.Errand`, `Bots.Step.GiveToTeam` | the step "Give to a team" of a workflow |
| `Bots.Templates`, `Hooks.BotTemplates` | what a new bot or team starts from |
| `Hooks.BotSignIn`, `Hooks.BotPassword`, `Hooks.BotMail` | nobody signs in as a bot, it keeps no password, no email goes to it |
| `Hooks.BotGuest` | what the wake of an item may use for whoever wrote it |
| `Hooks.BotHears`, `Bots.Chat` | a message in a room where a bot lives, and what is said back there |
| `Hooks.BotWords`, `Bots.Forget` | somebody in a chat asks for a person, or to be forgotten |
| `Bots.Earlier` | what a wake is told of the talk before |
| `Bots.Rooms` | the rooms a team or a bot lives in, and a rule for all of them on one platform |
| `Hooks.BotPage`, `Hooks.BotTeamPage` | the tabs and buttons of one bot's and one team's page, on `"dashboard:page_parts"` (`automation.bot`, `automation.bot_team`) |

## From a message to an answer

1. A person writes in "Talk to it", or your code calls
   `MishkaAutomation.say_to_bot(%{bot_id: id, text: "…", kind: :question}, actor: person, tenant: site_id)`.
   The item is kept as `waiting`.
2. A job locks the bot and counts its wakes of the day. The item is `taken` and its run starts, or it is
   put off to the next day and the owner is told once.
3. The run thinks as any agent step: its turns, tool calls and cost are on the run's page.
4. When the run ends, the item keeps the answer and its sources, or why there is none, and who wrote it is
   told in the CMS.

An item written with `wake: false` waits until something else wakes the bot. A paused bot starts nothing. An
archived one ends what waits, and its account holds nothing.

## What writes to a bot

A person writes with `say_to_bot`. A bot's own schedule (`schedule`, a cron line in the site's time zone) puts its one
job in its mailbox each time it is due, and once while the last one still waits. A workflow gives a team one item with
the step "Give to a team". A signal the bot names in `signals` writes too ([below](#a-signal)). A chat writes by itself ([below](#in-a-chat)). Your own code writes for a guest with
`Bots.Mail.hear/2`:

```elixir
{:ok, item} =
  MishkaAutomation.Bots.Mail.hear(site_id, %{
    bot_id: bot.id,
    text: "Where is my order?",
    kind: :question,
    talk: "telegram:81",
    room: "81",
    guest: "telegram:4711",
    guest_name: "Mona"
  })
```

- `from_id` in place of `guest` for a person of the site whose account is linked. Their wake may use what they may.
- `wake_key` for a reason that may come twice: while the first still waits, the second one is counted on it.
- Follow `Topics.bots/1` for the event `item`. Once it ended, `Bots.Mail.reply(item)` is `{:say, text}` or `:silent`.
- `Bots.Mail.wants_person(item)` when somebody in the chat asks for a person.

An item of a chat that meets a cap ends at once with one fixed sentence and no model call: 20 answers a day for one
guest and 200 in one room (both are settings of the bot), the bot's wakes of the day, and its runs at once. The
same writer hears the sentence once a day. A run that waits, for a card or
anything else, takes none of the bot's runs at once. Answered while the bot is full, it goes on in its turn, before
what came later.

## In a chat

A room of a chat has one team or one bot that lives there, picked on the page of the channel. What is written there
wakes that bot, or the lead of that team:

1. `Hooks.BotHears` answers `"automation:channel:heard"` after the workflows and the decision cards, and only when
   none of them took the message. It listens to direct messages, mentions, replies and commands, and to every message
   of a room that is not set to mentions only. Another bot's message wakes nobody.
2. One message is one item, by its `event_key`, also when the platform sends it twice.
3. A linked person who writes in a private chat is that person, with their own rights. Everybody else, and a linked
   person in a group, is a guest. "Who may give work" of the room says whether it is work or a question.
4. The answer goes out as the room and its account allow (`MishkaAutomation.Channels.Reply`):

| The room says | The answer |
|---|---|
| By itself | goes out under the message, in its thread |
| Asks first, or the answer has a link out of the site or tells more than the writer may read | waits as "Reply ready" with why, until a person sends it |
| Never | stays in the mailbox. While the room never answers, a message wakes nobody |

What a person writes in the bot's place goes to the chat too, once they press it. If the chat is gone, the page says
so and keeps the item open. A held team keeps its mail; with "Tell them" on, the chat hears once that it takes longer.
A person and a room have a limit for each day, after which the chat hears one fixed sentence.

A wake is told what was said before in the same talk: the last six messages of 24 hours at most, with their answers.

The first answer to a writer begins with what a bot is: that an AI writes its answers, how to reach a person, how long
what they write is kept, and how to have it deleted. Two things need no model (`Hooks.BotWords`). Both work as the
whole message, in English or in the site's language, and as a command:

| They write | Then |
|---|---|
| "Talk to a person", `/person` | The bot is silent for them, not for others in the room. Their wish stands in the mailbox, and whoever answers for the bot is told which room they wait in. The talk is the bot's again as in [A person in its place](#a-person-in-its-place) |
| "Forget me", `/forget` | What they wrote on that account goes, with the answers, the notes a chat room gave to Knowledge and the link to their account of the site, and they are told what stays. An item is emptied at once and deleted a day later, so today's limits still count it (`Bots.Forget`) |

What stays after "Forget me" holds none of their words: that a message came, how a run ended and what it cost, and the
receipts. A card a person decided on stays as it is, and so does what a workflow made of a message. An extension that
keeps words of a chat deletes them on `"automation:channel:forget"`. Why it is so:
[ADR 0094](adr/0094-a-writer-of-a-chat-can-reach-a-person-and-be-forgotten.md).

"Rooms" on a team's page shows, for one platform, who may do what there. A rule set there is set for each of the
team's rooms on it, and is never looser than the account's own. "Pause the team here" rests those rooms alone.

## What it may use

A person gives a tool with `MishkaAutomation.give_bot_tool(%{bot_id: id, name: "…", why: "…"}, …)`, and only one they may use
themselves. The bot's account then holds the narrowest permission the tool needs, and loses it with the tool.

| Policy | A call |
|---|---|
| Runs alone | goes, unless the site's rule of the tool or the bot's level asks first |
| Asks first | waits on a card in Decisions for 24 hours |
| Never | is not offered, and the account holds nothing for it |

Whoever wrote decides the rest, asked again at each call:

- **A person of the site** gets a tool only while they may use it themselves.
- **A chat's message** makes every tool that changes something ask first, whatever the policy says.
- **A guest** gets no tool that changes something. They read what an extension opened to anyone, and with
  `knowledge.search` the records the site published, never a note.

An answer goes out at once, unless its item says `asks_first: true` or its room asks first: then it waits as
"Reply ready" until a person sends it, changes it or drops it.

A bot searches every memory shared with the whole site. With `memories` it searches those alone, whatever the model
names in a call. Only a memory shared with its own site can be one: a bot answers people who may not read a project's
notes.

A bot with a model of its own (`model_id`) may name the one that answers when that model is down or refuses
(`fallback_id`). One that did not pass Safety is left out, and the page of the bot says so.

## A signal

"Add a signal" under "It wakes when" takes the name of a signal: one the site's workflows start on or send, one a bridge
sends, or a new one. In code it is `signals: ["order.paid"]`.

What the signal brings stands in the bot's mailbox below its job, as data and not as an instruction, with every secret
hidden. It is a wake like any other: the wakes of the day, the budget, a pause, a hold and the team's quiet hours are the
same.

| The signal | What happens |
|---|---|
| comes again with the same event id | nothing: one event is one wake |
| comes without an id, with the same data, while the first waits | one wake, told twice |
| comes more than 20 times while the bot cannot wake | what comes over 20 is one item with the newest data |
| was sent by a step of a run a person or a schedule started | the bot's tools go by their policy |
| came another way (a bridge, `MishkaAutomation.signal/4`) | a tool that changes something asks a person first |
| is deeper in a chain of workflows and bots than the site allows | nobody wakes |

## A rule to keep

"Talk to it" with "A rule to keep" keeps the message as a rule, without a wake. Every later wake is told its rules
before the message it woke for. A rule said to a bot of a team is the team's. A bot on its own and a team keep 30 each.
A guest's message never becomes a rule. The rules stand on "What it may use" of the bot and on the settings of the
team, each with "Take it away" and Undo.

## Its level

A bot and a team start at level 2 at most, and go up one level at a time: somebody asks, with the evidence of the
wakes, and a person who may raise levels answers in Decisions. A role in a project does not raise a bot. Going down
needs no evidence and is at once. A team stands on the evidence of its lead: it goes up with it, and falls with it
when the lead falls by itself, with every bot that would stand above.

## A person in its place

"Answer in its place" stops what the bot is doing for the item, and the talk is the person's. The bot is silent in
it: what comes waits for the person, who is told. The talk is the bot's again with "Give the talk back to the bot",
or 24 hours after its last message.

An item can also go to another bot of the team or come back later. One that is not the team's job goes to the lead of
another team of the site with its thread (`:send_on`), or is closed (`:close`): whoever wrote it is told in the person's
own words (`say`), or nobody is (`tell: false`). Each leaves a line on
the item with who did it.

## Teams

| What stops a team | How it goes on |
|---|---|
| a person's hold | they lift it, or another person does with a reason; the last one counts |
| its budget of the month is spent | the card in Decisions raises it, somebody changes it on Trust and budgets, or the month ends |

A held team starts nothing and loses no mail. A run that goes finishes. The level of a team is the most any of
its bots works at. Its lead stays in it until another leads. Archiving a team is for good: its mail is told, moved to
another team or closed, and its bots go on alone or end with it.

### A part of an item

A bot in a team is told who else is in it. It ends its wake with an answer, or hands up to five parts to others, each
an item of its own under the first one. Once all of them ended it wakes again with what they came to, and answers.
Whoever wrote hears that one answer. The team says:

| Setting | What it does |
|---|---|
| `depth` | how deep a part may go, 1 to 3. It never goes back to a bot it came through |
| `stuck` | the third wake for one item with no answer asks a person, or gives the item back to the lead |
| `quiet` | none, 22:00 to 07:00, or weekends: what a schedule or a signal brings waits until they end |

A part is held to whoever wrote the first item, a guest too.

### The step "Give to a team"

`team.give` puts one item in the mailbox of a team and waits up to `hours` (24, at most 168). Its outcomes are
`answered`, `failed`, `closed` and `late`, and its output has `answer`, `notes`, `bot`, `item_id` and `why`. The team
works for the person the run acts as. What it spends counts on the team's budget, and the run's `max_cost` and the
budgets of its groups hold for it too: the stricter one stops.

## What a bot or a team starts from

The windows "New bot" and "New team" offer templates. Yours joins them with a hook:

```elixir
defmodule MyShop.Hooks.BotTemplates do
  use MishkaInstaller.Event.Hook, event: "automation:bots:templates", initial: %{priority: 50}

  @impl true
  def call(%{templates: templates} = data) do
    mine = %{
      key: "shop_answers",
      label: "Order questions",
      summary: "Answers where an order is.",
      name: "Order helper",
      job: "Answers where an order is, from the shop's own record.",
      tools: ["shop.my_orders"]
    }

    {:reply, %{data | templates: templates ++ [mine]}}
  end
end
```

A team is one with `kind: :team`, the key of its `lead`, the keys of its `members` and its `rules`
(`MishkaAutomation.Bots.Template`). A tool that whoever makes the bot may not use themselves is left out.

## Who may do what

| Permission | May |
|---|---|
| `automation:bots` | read the bots, and the items they wrote |
| `automation:bots` with `automation:knowledge` and what the bot's tools need | read every item |
| `automation:bots:write` | make, change, pause and archive a bot, give it a tool they may use themselves and a rule, and write to it; the same for a team, its holds, its mail and its talks |

Whoever makes a bot answers for it unless they pick another: they hear when it fails or used its wakes of the day,
and lend it no right, as it acts under its own account. A master may answer for one, picked by a master alone
(`shared?: :master` of the core's `SameSiteReference`). A site's people read "A master" for a master who answers or wrote. An item goes 90 days after it
ended, and with the account of the person who wrote it.

Two people may have one bot, one team or one room of a chat open at once. What each changed stays, and a field both changed
is refused for the second, who sees the other's value and saves again to keep their own
(`MishkaAutomation.Resources.Changes.StillAsOpened`).

## Live, and what is measured

`MishkaAutomation.Topics.bots/1`: the event `bot` with a `Bot`, `team` with a `BotTeam`, `hold` with a `BotHold`, `talk` with a `BotTalk`, `item` with a
`BotItem`, `tool` with a `BotTool`, `rule` with a `BotRule`. Telemetry
is in `MishkaAutomation.Bots.Wakes` and `MishkaAutomation.Bots.Handoffs` and names ids and numbers, never a text.

The notices `automation:bot:answered`, `automation:bot:capped`, `automation:bot:person` and `automation:bot:slow` have their switches under Settings,
Notifications.

## Not built yet

Signals that wake a bot, notes a site marks for its visitors, and picked memories. Each is pale on the pages with what it waits for, and in [TODO.md](../TODO.md) under "Bots".
