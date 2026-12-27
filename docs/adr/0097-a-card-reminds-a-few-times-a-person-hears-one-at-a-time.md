# 97. A card reminds a few times, a person hears one at a time

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0007 (a decision card is its wait), [mishka_cms_core#262](https://github.com/mishka-group/mishka_cms_core/issues/262)

## Why

A card reminded its people every 30 minutes until somebody answered, with no end, and each card did so for itself. Ten
cards that waited over a day gave a person hundreds of messages. A bell that never stops is a bell nobody reads, so the
first reminder, the one that helps, was lost with the rest.

## The decision

1. **A card reminds a few times, each later than the one before.** The first comes after "Remind after", and the time
   to the next doubles: with 30 minutes at 30, 90 and 210 minutes. "Remind at most" (once, 3 times, 5 times; 3 as it
   comes) says how many. After the last the card is quiet and stays in the deck; at its end the site's "When it ends"
   does what it did.
2. **A person gets one reminder of a site in the time of "Remind after",** however many cards wait. A card whose
   reminder falls inside that time counts it as sent, so the number of cards never makes more messages.
3. **The words say how many wait.** Who more than one open card waits for reads "12 decisions wait for you" with the
   title of the oldest, and the link opens the deck. The number is true when it is read: a person has one unread
   reminder of a site, the next takes its place, and after any change of a card the unread ones say the new number, or
   are taken back once nothing waits. A reminder that was read stays as it was. This stands on what the core keeps for
   it (`replace_key`, `restate/2` and `withdraw/1` of `MishkaCmsCore.Notify`); with a core that has none of them, each
   reminder is a row of its own that stays until it is read.
4. **An email goes to the people the bell's reminder goes to,** so both rules hold for it with nothing more to set.
5. **A card that goes on to somebody else, by itself or by hand, starts from zero:** that person was reminded of
   nothing yet. They are among the people it reminds, whether the card names them or not.

## How it is held

The core writes notifications in a job, so two cards due in the same minute would both find that nobody was told. The
reminders of one site that have somebody left to tell therefore ring one after the other: a Postgres advisory lock is
held while a reminder reads who was told and hands the bell over, until the card's change commits. Who was told is
read from the notifications and from the core's jobs that have yet to write them. The people and the words are found
before the lock, and the emails go after the commit. A card whose people were all told never asks for the lock, so of
many cards due together only the first few wait for each other. No table or column was added.

## What it means for what is there

- A card that had its reminders already sends none at its next turn and is not looked at again.
- The messages that exist stay: the core trims read ones after 30 days and every one after 180.
- A workflow keeps its own "Remind after". How many times is the site's.
