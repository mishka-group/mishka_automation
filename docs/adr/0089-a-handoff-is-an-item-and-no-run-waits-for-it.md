# 89. A handoff is an item, and no run waits for it

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0057 (a bot is an account and a workflow), 0087 (teams), 0088 (tools and rules); #58, #38

## Why

A lead splits work among its team and puts the answers together. A model that calls another model from inside its own
run holds that run, its place among the bot's runs at once and its money for as long as the other thinks, and a person
sees neither part. And a team that talks to itself can go round without end.

## The decision

1. **A part is an item** in the mailbox of the bot that gets it, with the item it is of as its `parent`. It has a wake, a
   cost, an answer and a page like any other, and a person can answer it, give it on or close it.
2. **The wake ends when it hands on.** The item waits as `:parts` with no run. Once each part ended, its bot wakes again
   with what they came to. Runs of a workflow that wait for each other would have held a place each.
3. **The site holds the limits, the model none.** A depth of 1 to 3 (2 unless a person says another), never back to a bot
   the part came through, only in the team, five parts a wake. A line that breaks one is dropped, and what is left counts.
4. **The third wake with no answer asks a person**, or gives the item back to the lead. No model judges "progress": an item
   that hands on for the third time made none.
5. **Who asked goes along.** A part keeps the person, the guest, the room and whether words from outside started it, so no
   bot on the way may more than the first.
6. **A workflow gives a team one item** with the step "Give to a team" (`team.give`), and waits outside its run, as a task
   for a coding agent does. The item works for the person the run acts as.
7. **A bot's schedule is a field of the bot** and a trigger of its row, not a start of its hidden workflow: a second start
   would have made a second way to a wake, past the mailbox, its caps and its holds.
8. **What a bot or a team starts from is a list of an event** (`"automation:bots:templates"`), so an extension brings its own.

## Consequences

- An answer that takes two wakes costs two. A lead that knows the answer gives it in one.
- The spend of a part counts on the team, whoever began it. The limits of a run that gave the work hold there too
  (`Bots.Allowance`), so the stricter one stops. Wakes side by side may pass it by the calls that are out at that moment.
- A wake nobody wrote for (a schedule, a signal) waits for the end of the quiet hours. A person still wakes a bot then.
