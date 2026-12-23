# 50. A start over its minute waits, and past a limit it is counted

2026-12-23. #343, part of #143. Changes what `per_minute` did since #15: refuse.

## Why

A workflow starts at most `per_minute` runs a minute. What came past that was stored as a skipped
signal and started nothing, ever: 300 orders sent again after an outage lost 240. But the same limit
is also what bounds the rows a flooded webhook can write, so "keep everything" is no answer either.

## The decision

1. **A start over its minute is a held run** (`held_for: :per_minute`), with its input and the
   version that was live when its event came. No new table and no message broker: the run is the row a
   person can open, stop and run again, and the release that already starts held runs starts these.
2. **They begin in the order they came.** While one waits for its minute, a new event waits behind it,
   also when the minute has room. One unique job a workflow comes as the oldest start of the minute is
   a minute old, and lets as many begin as the minute, the workflow's slots and the site's allow. No
   job exists while nothing waits; the five-minute sweep makes a lost one again.
3. **How many may wait is a limit** ("Starts that may wait", 5,000) and **how long** ("A start waits at
   most", 24 hours), the site's, and a workflow's own under them.
4. **Past the limit a start is turned away and counted.** No run and no signal: one row a trigger and a
   minute is raised (`MishkaAutomation.StartCount`), from a node's memory every five seconds. The
   webhook answers 429 with `retry-after: 60`, so a sender that tries again loses nothing.
5. **A start that waited too long is counted the same way.** It ends as cancelled with a sentence,
   keeps its input, and can be run by hand.
6. **What starts nothing cannot fill a table either.** Calls nobody signed, repeated and skipped ones
   are kept as signals 60 times a minute for a trigger, and counted past that.
7. **The owner is told once** as a spell of turning away begins and once as it ends, and once a day of
   starts that waited too long. The pages count: the Triggers tab, the workflow's row, one Control
   room line a minute.

A person's own run waits for no minute, is never turned away, and never ends for having waited.

A start also waits here, by the same rules, while a tool its workflow can't run without is off
(ADR 0055).

## Two servers

The minute, the number that waits and the slots are read under the site's start lock, which a fire
and the release both take, so any number of servers hold them together. Only "this workflow is full"
is remembered by a server for itself, for a second, to answer a flood without a query; one caller a
second asks the database again, and every server forgets it when a start begins.

## The cost, in numbers

- A start under its limits: the same four reads under the lock as before (the minute, what waits, the
  workflow's slots, the site's).
- One turned away: five reads for one caller a second on a server, none for the others.
- 20,000 calls: 101 runs, 101 signals and one counted row a minute.
- What waits holds its whole input, so the most a flood can store is the limit times the size a call
  may have.

## Not chosen

- Broadway with a queue of its own: a second place for work to be lost, watched and moved, for what one
  table and Oban do. The comment of 2026-12-23 on #143 holds the comparison.
- A start that is dropped when it is old without a word: it is as lost as one turned away.
