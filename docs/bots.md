# Bots

A bot has one narrow job, its own limits and a person who answers for it. A team is a few of them with one
mailbox, one budget and a lead. How both are built and why:
[ADR 0057](adr/0057-a-bot-is-an-account-and-a-workflow-nobody-opens.md) and
[ADR 0087](adr/0087-a-team-holds-its-bots-by-rows-and-a-budget.md). The chats people reach it from:
[channels.md](channels.md).

## Who does what

| Module | Does |
|---|---|
| `Bot` | the row: who it is, its tools, level and caps; pause, resume, archive, restore |
| `Bots.Account` | its account: made, renamed, opened for its tools, ended |
| `Bots.Body` | the workflow it runs as, published again with each change |
| `BotItem` | one item of its mailbox, from `waiting` over `taken` to `answered` or `failed`; `person` while a person has its talk, `closed` when it was not the bot's job |
| `BotTeam` | a team: its job, its level, its lead, what it does with mail while it is held |
| `BotHold` | one person's hold on a team, with why; lifted ones stay as what happened |
| `BotTalk` | a talk a person took over, until it is given back or 24 hours pass |
| `Bots.Mail` | how something reaches a bot, what it says back, and what a person does with an item |
| `Bots.Teams` | makes and ends a team, and carries its holds to its bots |
| `Bots.Wakes` | begins a wake under the caps, ends an item with its run, tells who must know |
| `Bots.Sources` | keeps of the notes an answer names those its searches found |
| `Bots.Tools` | the tools a bot may be given, and what each needs |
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
| `automation:bots` with `automation:knowledge` | read every item |
| `automation:bots:write` | make, change, pause and archive a bot, and write to one whose every tool they may use; the same for a team, its holds, its mail and its talks |

A site's people read "A master" for a master who wrote. An item goes 90 days after it ended, and with the
account of the person who wrote it.

## Live, and what is measured

`MishkaAutomation.Topics.bots/1`: the event `bot` with a `Bot`, `team` with a `BotTeam`, `hold` with a `BotHold`, `talk` with a `BotTalk`, `item` with a
`BotItem`. Telemetry
is in `MishkaAutomation.Bots.Wakes` and names ids and numbers, never a text.

The notices `automation:bot:answered`, `automation:bot:capped`, `automation:bot:person` and `automation:bot:slow` have their switches under Settings,
Notifications.

## Not built yet

A lead that hands work on by itself, tools that write, chats, schedules and signals that wake a bot, what a visitor
may be told from the notes, skills and picked memories. Each is
pale on the pages with what it waits for, and in [TODO.md](../TODO.md) under "Bots".
