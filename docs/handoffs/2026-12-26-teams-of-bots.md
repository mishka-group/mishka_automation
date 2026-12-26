# Teams of bots, their mailbox, tools, rules and level

2026-12-26. #58, #38, #59. How it works: [../bots.md](../bots.md); why: [ADR 0087](../adr/0087-a-team-holds-its-bots-by-rows-and-a-budget.md);
[ADR 0088](../adr/0088-a-bots-tools-and-rules-are-rows-and-the-run-holds-them.md);
[ADR 0089](../adr/0089-a-handoff-is-an-item-and-no-run-waits-for-it.md);
the words: [../../GLOSSARY.md](../../GLOSSARY.md). Before it: [2026-12-23-one-bot.md](2026-12-23-one-bot.md).

## Done

- **Mailbox.** `Bots.Mail.hear/2` is the way in for a chat, a schedule or a signal. The same reason twice is one item with a
  count. A cap of a chat ends an item with a fixed sentence and no model call.
- **A person in its place.** Answer, give, put away, close, open again, give the talk back: on a bot's page and a team's.
- **Holds.** A person's hold (`BotHold`), several at once, and the budget's. A held team starts nothing and loses no mail.
- **Teams.** Made whole or not at all, with a lead and a month's budget; the page with its six tabs; "Move to another
  team"; archived for good, with its mail told, moved or closed.
- **Tools.** A row a tool with its policy (`BotTool`), given with why, taken away with Undo; what a guest, a person and a
  chat may reach is asked at each call. Skills are given and taken there too.
- **Reply ready.** `asks_first: true` on an item keeps its answer until a person sends, changes or drops it.
- **Rules.** "A rule to keep" and the field on an answer (`BotRule`), told to every later wake.
- **Level.** `Bots.Levels`: asked for, given in Decisions, lowered; a team moves with its lead.
- **Handoffs.** A bot hands parts to its team and answers once they are back (`Bots.Handoffs`); depth, no circle, three
  wakes, quiet hours (`Bots.Quiet`).
- **A schedule of its own** (`schedule` of a bot), through the mailbox like all else.
- **"Give to a team"** (`team.give`, `Bots.Errand`), and templates on `"automation:bots:templates"`.
- **Not its job.** An item is sent on to another team, closed with words to its writer, or closed (`ItemAwayForm`).
- **Sent.** A team's mailbox shows what went to a chat, and "Send it again" for what the chat did not take
  (`BotItem`'s `undelivered`, `Bots.Page.lost/2`).
- **Beside the boards** at 1280, 768 and 390 pixels. What stays another way than drawn: a person's answer keeps the bot
  silent in the talk, so its window has no "close after it"; a bot on its own is a row and no card; whom a notice reaches
  is each person's own choice in the notification centre.
- **Real where a sample stood:** the teams on Bots, "Bots on duty" on the Overview, the teams on the live map, a budget for a team.

## To run it on a host

`mix ash.codegen <name>` and `mix ash.migrate`: the tables `mishka_automation_bot_teams`, `_bot_holds`, `_bot_talks`, `_bot_tools` and `_bot_rules`, and
new columns on `_bots` and `_bot_items` (a bot's schedule, an item's place among parts and its step). No new permission: a team is under `automation:bots` and `automation:bots:write`.

## Pale on the pages, with its reason

Picked memories, a fallback for a bot with a model of its own, and the quality checks (#335). The first two have their
line in `TODO.md` under "Bots".

## Next

A chat wakes a bot since then (`Bots.Chat`, [In a chat](../bots.md#in-a-chat)).

## Good to know

- Two resources whose gervaz forms name each other do not compile (`relation` asks for the other's key type): the form
  that would close the ring is one of its own in `bots/__page/`.
- An error of an `Ash.update` inside a transaction throws to the outermost one. To say it in other words, call it with
  `rollback_on_error?: false` (`Bots.Body.keep/2`).
- A wake is begun, and an item is moved, with its bot locked (`Bots.Wakes.locked/1`). Whatever else changes an item takes
  that lock first.
- Bots of one team wake on the queue of the engine's jobs, their runs' steps on the queue of runs: a test that wants one
  wake alone runs `Wakes.begin/1` and drains without the first.
- A team's budget is found at each call by the workflow its bot runs as (`Spend.Subject`).
