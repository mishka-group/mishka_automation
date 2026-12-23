# 47. A stopped run takes nothing from its running step

2026-12-23. #319.

## Why

A person pressed Stop while a step ran, and the run went on. The step's answer was written over the
stop: the next step started, a failed step was tried again, the run ended "failed" and its owner was
told so. It was so since the engine's first version. The job that runs a step holds the run as it
read it, and every write it made afterwards named the row and never asked what the row said now.

## The decision

1. **The write asks, not a check before it.** What a step brings back is written only while its run
   is queued, running or waiting, and, in a branch, while that branch runs. The condition is part of
   the update (`change filter(...)`), so of a stop and a step's end in the same moment the database
   takes the first. It costs no query.
2. **One place.** Every step run ends in `Engine.Walk.settle/3`, which answers `{:ok, step_run}` or
   `:over`. After `:over` nothing follows: no try, wait, effect, outcome or next step. The run's own
   writes (`:progress`, `:advance`, `:fail`, `:wake`) carry the same condition.
3. **A new row asks too.** A step run, a wait and a group's gate are inserted, and an insert has no
   filter. A step run is recorded `cancelled` when its run is over, and then does not start. A wait
   and a gate read their run under a share lock in the same transaction.
4. **The stop marks the step it cut** (`StepRun :stop`), in its own transaction. What the step brings
   back later is kept on that step run and told in its log ("ended after the run had stopped it.
   Nothing followed."), and moves nothing.
5. **The work ends where it can.** After the stop, `Run :end_work` cancels the jobs that work on the
   run with `Oban.cancel_all_jobs/2`. The queue that runs one ends its process, on whichever node, and
   the step's request with it. A step run recorded in the same instant as the stop is stopped here,
   and one of a branch reads `cancelled`, not `skipped`. What its model calls held of a budget is given back.
6. **A stop that comes second says so**: "This run had already ended, so nothing was stopped."
7. **A stop takes the run's open waits before the run**, the order in which a card's answer takes
   them, so the two never wait for each other.

## What does not change

- Archiving a workflow, pausing it or publishing a new version never stopped the runs under way: they
  go on, each on the version it started with. "Run again" makes a new run.
- A run kept in memory holds no row to write over. Its stop ends its process.

## What it costs

- A stop makes a few queries more, a wait and a gate one more each, and a step none.
- An outside service may have got the call already, and nothing takes it back. The run's page says so.
- A model call that is cut leaves no usage row, so what the provider charges for it is not counted.
- A plugin's hook after a step is called before the write, so it may hear of an answer that was then
  refused.
