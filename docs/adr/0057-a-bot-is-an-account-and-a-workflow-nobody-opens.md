# 57. A bot is an account and a workflow nobody opens

2026-12-23. #22, #38, #59.

## Why

A bot thinks, calls tools, spends money, waits for a person and is stopped. A run of a workflow does all of
that already, with its levels, budgets, caps, journal and cards. A second engine for bots would be a second
place for each of those rules, and the two would drift.

What a bot does must also stand under its own name, and must be allowed or refused by the same rules as
anybody's. The CMS has those rules for accounts.

## The decision

1. **A bot has an account of its own** on its site (`MishkaAutomation.Bots.Account`), made with it. It holds
   what its tools need and nothing else. Nobody signs in to it, no email leaves for it, it keeps no
   password, and it never leaves its site. Archiving the bot ends its permissions, its agent keys and its
   tokens in one transaction.
2. **A bot runs as a workflow of its own** (`MishkaAutomation.Bots.Body`), with one agent step made from
   the bot's row. Each change of the bot publishes a new version of it. It is on no list of workflows, no
   project role reaches it, and its address opens the bot's page.
3. **What reaches a bot is an item of its mailbox** (`MishkaAutomation.BotItem`), a row before anything is
   thought. A wake is one run, started by the bot's account, with why it woke in `reason`. The item ends
   as the run ends: with an answer and the notes it came from, or with why there is none.
4. **Its caps are counted in the database**, under a lock on the bot: how many wakes a day, how many at
   once, how long one may take. An item over the day's wakes waits for the next day.
5. **A person reaches through a bot nothing they may not use themselves**: they give it only tools they may
   use, and they write only to a bot whose every tool they may use.
6. **A source is one the run really found**: the answer names notes, and only those a search of the same run
   answered are kept.
7. **A bot reads what the whole site may read**, and only reads for now. A tool that writes comes with the
   question it asks first.

## The level

Level 1 asks a person before every step, reading included (`MishkaAutomation.Trust.Gate`), so a bot at level
1 asks before each wake. A new bot starts at level 2, where it reads and answers alone. The design starts it
at 1; there the first thing a person writes to a new bot would wait for a card.

## Consequences

- Budgets, spend, the run page, the journal and the cards work for a bot with no line of their own.
- A list of people asks `Bots.Account.person_expr/0`, a list of workflows asks `listed`. A new list that
  forgets it shows a bot as a person or as a workflow.
- A chat, a schedule or a signal wakes a bot by writing an item, nothing else.
