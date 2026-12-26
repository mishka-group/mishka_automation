# The mailbox, holds and budget of bots, and their teams

2026-12-26. #58, #38, #59. How it works: [../bots.md](../bots.md); why: [ADR 0086](../adr/0086-a-team-holds-its-bots-by-rows-and-a-budget.md);
the words: [../../GLOSSARY.md](../../GLOSSARY.md). Before it: [2026-12-23-one-bot.md](2026-12-23-one-bot.md).

## Done

- **Mailbox.** `Bots.Mail.hear/2` is the way in for a chat, a schedule or a signal. The same reason twice is one item with a
  count. A cap of a chat ends an item with a fixed sentence and no model call.
- **A person in its place.** Answer, give, put away, close, open again, give the talk back: on a bot's page and a team's.
- **Holds.** A person's hold (`BotHold`), several at once, and the budget's. A held team starts nothing and loses no mail.
- **Teams.** Made whole or not at all, with a lead and a month's budget; the page with its six tabs; "Move to another
  team"; archived for good, with its mail told, moved or closed.
- **Real where a sample stood:** the teams on Bots, "Bots on duty" on the Overview, the teams on the live map, a budget for a team.

## To run it on a host

`mix ash.codegen <name>` and `mix ash.migrate`: the tables `mishka_automation_bot_teams`, `_bot_holds` and `_bot_talks`, and
new columns on `_bots` and `_bot_items`. No new permission: a team is under `automation:bots` and `automation:bots:write`.

## Pale on the pages, with its reason

A lead that hands work on by itself, quiet hours, three wakes with no progress; a level that is lowered or asked for;
the rooms of a team. Each has its line in `TODO.md` under "Bots".

## Next

1. Tools that write, with "Reply ready" asked first (#59).
2. A lead hands a part to a member and gets it back; templates; the step "Give to a team" (#58, #38).
3. A chat wakes a bot: a hook on `"automation:channel:heard"` that calls `Bots.Mail.hear/2` and answers with
   `Bots.Mail.reply/1` (ADR 0056).

## Good to know

- Two resources whose gervaz forms name each other do not compile (`relation` asks for the other's key type): the form
  that would close the ring is one of its own in `bots/__page/`.
- A wake is begun, and an item is moved, with its bot locked (`Bots.Wakes.locked/1`). Whatever else changes an item takes
  that lock first.
- A team's budget is found at each call by the workflow its bot runs as (`Spend.Subject`).
