# 87. A team is a mailbox, a budget and its holds; a wake stays a run

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0057 (a bot is an account and a workflow), 0084 (what follows from a run's stop), 0085 (a job ends inside
  its grace); #58, #38

## Why

Bots that share a job need one mailbox, one limit on what they spend, and one switch that stops them all. A second
queue, a second budget and a second lock for them would each have to learn what the engine knows already: what
happens when a server is lost, when two take the same thing, when a person answers late.

## The decision

1. **A team owns no work.** Its mailbox is the items of its bots (`BotItem.team_id`), so each item has one bot that
   holds it. A wake is still one run (ADR 0057), and what a lost server does to it is the engine's (ADR 0084, 0085).
2. **The bot's row is the lock.** A wake begins, and a person gives, answers, closes or puts away an item, with
   the bot locked. So of two at the same moment one wins, and the other finds the item as it stands then.
3. **The same reason is one open item.** Whoever writes names it (`wake_key`), and a second one that finds it still
   waiting raises its count (`times`) and leaves the newest words. An item a person moved has none any more.
4. **A hold is a row of a person** (`BotHold`), several at once, one a person. The team works again when the last
   is lifted; another's needs a reason. The first hold pauses the workflows of its bots, so nothing starts, whatever
   asks. A run that goes finishes.
5. **The other hold is the budget's**, and is counted, not kept: the team's row in `Budget`, by the rules every budget
   has, with its warning, its one card and its answer. A start it refuses leaves the item waiting (`put_off_by:
   :budget`), and the pass that lets budget-held runs go (`Wait :release_held`) lets the item go too.
6. **A cap of a chat is a sentence, not a wait.** A guest's or a room's answers of the day, the bot's wakes of the day
   and its runs at once end an item of a chat with a fixed sentence and no model call. Nobody in a chat waits until
   tomorrow for "yes".
7. **A person has a talk by a row** (`BotTalk`), for 24 hours after the last message. While it is there each new item
   of the talk waits for a person, and the wake that goes for it is stopped.
8. **Whose rights a wake has is asked at each tool call** (`Hooks.BotGuest`): a guest's get none, a person's those
   the person has now, both within the bot's own account.

## Consequences

- A bot, a chat, a schedule or a signal needs no word about teams, holds or budgets: it writes an item.
- What a team spends is found by its bots' workflows at each call (`Spend.Subject`), so a bot that moves counts where it
  is from its next call on.
- A guest of a chat hears nothing from the notes until a site can mark what a visitor may read.
- A lead hands on nothing by itself yet: a person gives the item. That is the next stage (#58).
