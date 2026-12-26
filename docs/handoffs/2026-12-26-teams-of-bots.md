# Teams of bots, their mailbox, tools, rules and level

2026-12-26. #58, #38, #59. How it works: [../bots.md](../bots.md); why: [ADR 0087](../adr/0087-a-team-holds-its-bots-by-rows-and-a-budget.md);
[ADR 0088](../adr/0088-a-bots-tools-and-rules-are-rows-and-the-run-holds-them.md);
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
- **Real where a sample stood:** the teams on Bots, "Bots on duty" on the Overview, the teams on the live map, a budget for a team.

## To run it on a host

`mix ash.codegen <name>` and `mix ash.migrate`: the tables `mishka_automation_bot_teams`, `_bot_holds`, `_bot_talks`, `_bot_tools` and `_bot_rules`, and
new columns on `_bots` and `_bot_items`. No new permission: a team is under `automation:bots` and `automation:bots:write`.

## Pale on the pages, with its reason

A lead that hands work on by itself, quiet hours, three wakes with no progress;
the rooms of a team; picked memories. Each has its line in `TODO.md` under "Bots".

## Next

1. A lead hands a part to a member and gets it back; templates; the step "Give to a team" (#58, #38).
2. A chat wakes a bot: a hook on `"automation:channel:heard"` that calls `Bots.Mail.hear/2` and answers with
   `Bots.Mail.reply/1` (ADR 0056).

## Good to know

- Two resources whose gervaz forms name each other do not compile (`relation` asks for the other's key type): the form
  that would close the ring is one of its own in `bots/__page/`.
- An error of an `Ash.update` inside a transaction throws to the outermost one. To say it in other words, call it with
  `rollback_on_error?: false` (`Bots.Body.keep/2`).
- A wake is begun, and an item is moved, with its bot locked (`Bots.Wakes.locked/1`). Whatever else changes an item takes
  that lock first.
- A team's budget is found at each call by the workflow its bot runs as (`Spend.Subject`).
