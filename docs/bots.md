# Bots

A bot has one narrow job, its own limits and a person who answers for it. A team is a few of them with one
mailbox, one budget and a lead. How both are built and why:
[ADR 0057](adr/0057-a-bot-is-an-account-and-a-workflow-nobody-opens.md) and
[ADR 0087](adr/0087-a-team-holds-its-bots-by-rows-and-a-budget.md) and
[ADR 0088](adr/0088-a-bots-tools-and-rules-are-rows-and-the-run-holds-them.md). The chats people reach it from:
[channels.md](channels.md).

## Who does what

| Module | Does |
|---|---|
| `Bot` | the row: who it is, its tools, level and caps; pause, resume, archive, restore |
| `Bots.Account` | its account: made, renamed, opened for its tools, ended |
| `Bots.Body` | the workflow it runs as, published again with each change |
| `BotItem` | one item of its mailbox, from `waiting` over `taken` to `answered` or `failed`; `person` while a person has its talk, `closed` when it was not the bot's job |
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
| `Hooks.BotSignIn`, `Hooks.BotPassword`, `Hooks.BotMail` | nobody signs in as a bot, it keeps no password, no email goes to it |
| `Hooks.BotGuest` | what the wake of an item may use for whoever wrote it |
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

A person writes with `say_to_bot`. A chat, a schedule or a signal writes with `Bots.Mail.hear/2`, and nothing else
wakes a bot:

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

An item of a chat that meets a cap ends at once with one fixed sentence and no model call: 20 answers a day for
one guest and 200 in one room (both are settings of the bot), the bot's wakes of the day, and its runs at once. The
same writer hears the sentence once a day.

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

A guest's answer goes out at once, and so does any other, unless its item says `asks_first: true`: then it waits as
"Reply ready" until a person sends it, changes it or drops it.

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

An item can also go to another bot of the team, come back later, or be closed as not the bot's job. Each leaves a line on
the item with who did it.

## Teams

| What stops a team | How it goes on |
|---|---|
| a person's hold | they lift it, or another person does with a reason; the last one counts |
| its budget of the month is spent | the card in Decisions raises it, somebody changes it on Trust and budgets, or the month ends |

A held team starts nothing and loses no mail. A run that goes finishes. The level of a team is the most any of
its bots works at. Its lead stays in it until another leads. Archiving a team is for good: its mail is told, moved to
another team or closed, and its bots go on alone or end with it.

## Who may do what

| Permission | May |
|---|---|
| `automation:bots` | read the bots, and the items they wrote |
| `automation:bots` with `automation:knowledge` and what the bot's tools need | read every item |
| `automation:bots:write` | make, change, pause and archive a bot, give it a tool they may use themselves and a rule, and write to it; the same for a team, its holds, its mail and its talks |

Whoever makes a bot answers for it unless they pick another: they hear when it fails or used its wakes of the day,
and lend it no right, as it acts under its own account. A master may answer for one, picked by a master alone
(`MasterNamed`). A site's people read "A master" for a master who answers or wrote. An item goes 90 days after it
ended, and with the account of the person who wrote it.

## Live, and what is measured

`MishkaAutomation.Topics.bots/1`: the event `bot` with a `Bot`, `team` with a `BotTeam`, `hold` with a `BotHold`, `talk` with a `BotTalk`, `item` with a
`BotItem`, `tool` with a `BotTool`, `rule` with a `BotRule`. Telemetry
is in `MishkaAutomation.Bots.Wakes` and names ids and numbers, never a text.

The notices `automation:bot:answered`, `automation:bot:capped`, `automation:bot:person` and `automation:bot:slow` have their switches under Settings,
Notifications.

## Not built yet

A lead that hands work on by itself, chats, schedules and signals that wake a bot, notes a site marks for its
visitors, and picked memories. Each is
pale on the pages with what it waits for, and in [TODO.md](../TODO.md) under "Bots".
