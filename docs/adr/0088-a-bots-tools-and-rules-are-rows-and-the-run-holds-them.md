# 88. A bot's tools and rules are rows, and the run holds them

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0057 (a bot is an account and a workflow), 0087 (teams); #59, #58, #22

## Why

A bot that may write needs limits that hold when its instructions do not: a message can talk a model into anything it
has a tool for. And what a person tells a bot to keep must reach the next wake, not only the talk it was said in.

## The decision

1. **A tool is a row with a policy** (`BotTool`): alone, ask first, never. It only tightens: the site's rule of the tool and
   the level still decide. Whoever gives one must be able to use it, and the bot's account holds the narrowest
   permission its tools need, written in the same transaction.
2. **The run decides, not the words.** What a guest may reach is settled before the model is asked: a tool that changes
   something is not offered, and a call of one is refused. A person's rights are read again at each call.
3. **A guest reads as nobody.** Records the site published and tools their extension opened to anyone, through their own
   policies with no actor. A note is never read for a guest, since a site cannot mark one for its visitors.
4. **What a chat asks for asks first** before it changes something, for a linked person too.
5. **A rule is a row** (`BotRule`), of a bot or of its team, and each wake is told it before the message. The design said a
   note in the memory of the team. A note would need a right in the project's memory that whoever writes to a bot often
   lacks, and would reach a wake only when a search finds it.
6. **A bot's level is its workflow's** (`Bots.Levels`), so the evidence, the card, the end of a raise and the ledger are the
   ones every workflow has. A role in a project raises no bot. A team stands on its lead.

## Consequences

- A tool of a new extension works for a bot with no word about bots in it, once a person gives it.
- An answer is shown to others only when they may use the tools it was made with.
- Rules cost tokens at each wake, so there are at most 30 of them, of 600 letters each.
