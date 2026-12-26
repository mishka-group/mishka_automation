# 86. The last writes of a server are made as Oban stops

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0015 (origin and depth), 0017 (memory runs), 0085 (a job ends inside the grace of its server)

## Why

Some counts and rows wait in memory so that a busy site does not cost a query each: the calls turned away (5 seconds),
the chains stopped for their depth and the memory runs' counts and uses of connections (a minute), their samples and the
agent receipts (a second). At a stop they were written in the application's `prep_stop/1` and in the receipt writer's
`terminate/2`, or not at all.

The CMS depends on Automation, so OTP stops the CMS first, with its repo. A stop of a real server showed that nothing of
it reached the database, and that `prep_stop/1` failed. So each deploy lost all of it, the memory runs were
drained after their database was gone, and an agent's last receipts were missing.

## The decision

1. **Oban's stop is the moment.** Oban runs Automation's queues in the CMS's own tree, after the repo and before the
   endpoint, so it stops between them. It says `[:oban, :queue, :shutdown]` in a process of each queue after that
   queue's last job, and waits for the handlers. `MishkaAutomation.LastWrites` is one; the CMS names nothing for it.
2. **Every queue writes.** What is held is taken as it is written, so the last queue to stop writes what its jobs left,
   and nothing is written twice.
3. **The queue `automation` drains the memory runs first,** within what is left of Oban's grace, and only when the whole
   server stops (`:init.get_status/0`): a queue that is stopped alone must not close the server to memory runs.
4. **`prep_stop/1` is gone.**

## What was not chosen

- **A child in the CMS's tree.** `MishkaCmsCore.Supervision` lists the core's own processes, so each CMS would have to
  name ours, or the core would need a new way to add them.
- **A stop hook in the core.** Oban has one.

## Consequences

- The counts are safe in any CMS. The receipts, and a memory run that reads settings, need the caches as well, which
  have to start before Oban (ADR 0085).
- Still lost at a stop: the ring of a workflow's last failures, which is kept in memory only, a memory run that outlasts the
  drain, and the counts of an open MCP's last minute, kept in the core's limiter.
- A server that is killed writes nothing, as before.
