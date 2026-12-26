# 84. What follows from a run's stop is written with it

- Status: accepted
- Date: 2026-12-25
- Links: ADR 0003 (effectively once), 0005 (branches and gates), 0006 (long steps), 0018 (subflows)

## Why

A run's job walked its steps, wrote where it stopped, and then did the rest one after another: the
branches' jobs, the job that goes on, the journal's last line, the signal that the run ended, the
look whether the run it waits for has already ended. A test that kills the server after each query of the
engine found what a server lost between two of them left behind:

- a run that ended, with no last line in its journal, and nobody told;
- a run that waits for ever for another workflow's run that has ended.

It found a third thing beside them: an answer that came while the parking job was not yet written
off by Oban queued nothing, since one job per run counts a job that still executes. Only the
scheduler, up to five minutes later, brought that run on.

## The decision

1. **The walk stays outside, the stop is one transaction.** `Run :advance` walks before any
   transaction. Its write, the jobs it queues, the journal's last line and its signals are one: all
   of it is there, or the job is tried again and writes it again. The same holds for a branch that parks.
2. **Nothing in that transaction leaves the database.** No step, model or plugin runs in it, and no
   message is sent: pages and the activity log are told by notifiers, after the commit.
3. **Locks go one way:** gate, its branches, the run (ADR 0005), then a child run a waiter waits
   for. A child's end locks no waiter. The answer of a wait is a job of its own, so a parking run
   never holds a wait's row.
4. **A wake queues a job even beside one that still executes.** `:wake` of a run or a branch counts only
   jobs not yet started. It can only wake one that is parked, so the older job has nothing left to walk.
5. **The scheduler is the net.** Each minute the trigger of `Wait :child_ended` answers a parked
   waiter whose child has ended, whatever lost the signal.
   Every five minutes `:left_waiting` of a run and of a branch ends the ones that wait while no wait and no
   group of theirs is open, with that reason: a restored or changed database, or an older engine, may
   leave one. It does not hand on the answer of the last wait, which may have been used already.
6. **A cursor that says what it waits for has it.** Where the cursor's data name the card it waits at (a
   person's look at a result, a failure or what the checks found), both are one transaction. In two, a
   server lost between them left a run that waited for a card nobody ever saw.

## Consequences

- `test/mishka_automation/engine/server_stop_moments_test.exs` kills the server after picked queries of a run, another few
  each time the suite runs. All of them run in the workflow "Server stops", started by hand after a
  change of the engine.
- A new thing that must happen when a run stops goes into `Changes.Advance`'s `after_action` when it is a
  row, and into a notifier when it tells somebody.
