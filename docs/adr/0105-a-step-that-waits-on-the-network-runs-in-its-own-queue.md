# 105. A step that waits on the network runs in its own queue

- Status: accepted
- Date: 2027-01-01
- Links: [#417](https://github.com/mishka-group/mishka_automation/issues/417), amends ADR 0006 (its queues and "steps
  at once"), ADR 0085 (when a job is cut)

## Why

A step holds its job's place in the queue until it answers. That is right for a step that works: ten places keep ten
database connections busy and no more. An agent does not work, it waits. Its model thinks for 20 seconds, and all that
time it holds a place, no connection and no processor.

So ten thinking agents filled `automation_runs`, and every other run of every site stood behind them. A site's "steps
at once" (4) made it worse for the site itself: four agents at work, and a run that only sends an e-mail waited.

Measured on one server with a pool of 10 connections: 500 agents may wait for their models at the same moment and the
database stays calm. What it does not stand is that many **starting** at the same moment: for the first five seconds a
query waited up to 228 ms for a connection, and a plain run 7 to 15 seconds.

## The decision

1. **A step type says its lane.** `lane: :work` (the default) does something here; `:call` waits for an answer from
   the network. Every `ai.*` type is `:call`. A plugin's type may say so for itself.
2. **The call lane has its own queue,** `automation_calls`, 50 on each server. A run hops: before a step of the other
   lane its job ends and queues the next one there, as it does at the end of a slice. A run has one job over both
   queues, and a branch too. What the engine does by itself between steps (it opens a group, closes a branch, ends the
   run) is no step and needs no hop.
3. **Two counts.** "Steps at once" counts the steps that work. "Model calls at once on this site" (20) counts those of
   the call lane. A job over its lane's count looks again after 5 seconds.
4. **A call still counts as a run:** in its workflow's "Runs at the same time" and in the site's "Runs at once". Those
   two are what a person promised themselves ("never more than five of this together"). They keep order and cost, and an
   agent that thinks is the dearest run there is. Only the count that protects the places for work lets it go.
5. **A door spaces the starts.** Oban hands a free queue all it can take in one statement, and its own options space
   the looks at the queue, not the jobs. So a job of the call lane takes the next free start time of its server and
   waits for it in place: 50 ms apart with a pool of 10 (twice the pool in a second). An idle door costs nothing. The
   job holds a place in the call lane meanwhile, which is cheap, and no connection. The step's own time starts after it.
6. **A call gets the whole grace of a deploy, less two seconds,** not 8 seconds (ADR 0085). What is cut there has been
   paid for, and a call lane may hold many.

## What else was weighed

- **A wider `automation_runs`.** One number for two things: wide enough for the agents it lets 50 working steps
  fight for 10 connections.
- **A queue of its own for each site.** A queue is a process and a poll on every server, and a CMS may hold
  thousands of sites.
- **The call outside Oban, the run waiting for a message.** A `Wait` row, a wake and a process nobody gives back after
  a crash. Oban already does all three, and a place in the call lane costs next to nothing.
- **A queue that grows slowly after the start** (`Oban.scale_queue/2`). It covers a server that starts, not 500 jobs set
  free at once, nor the jobs of a server that stopped.

## What it means for what is there

- Nothing to set. A site goes from 4 thinking agents to 20, and a plain run never waits behind them.
- A run with an agent between two working steps has three jobs where it had one, about 30 queries more.
- An answer that was paid for and cut is still asked again after a deploy. That is as before; the longer grace makes it
  rarer.
