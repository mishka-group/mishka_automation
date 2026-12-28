# Bots

A bot has one narrow job, its own limits and a person who answers for it. How it is built and why:
[ADR 0057](adr/0057-a-bot-is-an-account-and-a-workflow-nobody-opens.md). The chats people reach it from:
[channels.md](channels.md).

## Who does what

| Module | Does |
|---|---|
| `Bot` | the row: who it is, its tools, level and caps; pause, resume, archive, restore |
| `Bots.Account` | its account: made, renamed, opened for its tools, ended |
| `Bots.Body` | the workflow it runs as, published again with each change |
| `BotItem` | one item of its mailbox, from `waiting` over `taken` to `answered` or `failed` |
| `Bots.Wakes` | begins a wake under the caps, ends an item with its run, tells who must know |
| `Bots.Sources` | keeps of the notes an answer names those its searches found |
| `Bots.Tools` | the tools a bot may be given, and what each needs |
| `Hooks.BotSignIn`, `Hooks.BotPassword`, `Hooks.BotMail` | nobody signs in as a bot, it keeps no password, no email goes to it |
| `Hooks.BotPage` | the tabs and buttons of one bot's page, on `"dashboard:page_parts"` (`automation.bot`) |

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

## Who may do what

| Permission | May |
|---|---|
| `automation:bots` | read the bots, and the items they wrote |
| `automation:bots` with `automation:knowledge` | read every item |
| `automation:bots:write` | make, change, pause and archive a bot, and write to one whose every tool they may use |

Whoever makes a bot answers for it unless they pick another: they hear when it fails or used its wakes of the day,
and lend it no right, as it acts under its own account. A master may answer for one, picked by a master alone
(`shared?: :master` of the core's `SameSiteReference`). A site's people read "A master" for a master who answers or wrote. An item goes 90 days after it
ended, and with the account of the person who wrote it.

## Live, and what is measured

`MishkaAutomation.Topics.bots/1`: the event `bot` with a `Bot`, the event `item` with a `BotItem`. Telemetry
is in `MishkaAutomation.Bots.Wakes` and names ids and numbers, never a text.

The notices `automation:bot:answered` and `automation:bot:capped` have their switches under Settings,
Notifications.

## Not built yet

Teams, tools that write, chats, schedules and signals that wake a bot, skills and picked memories. Each is
pale on the pages with what it waits for, and in [TODO.md](../TODO.md) under "Bots".
