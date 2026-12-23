# 5. Branches are rows with a counting gate; every step stays Durable

Amended by ADR 0006: point 7 (the beat) is replaced by checkpointed slices, and groups may nest.
Amended by ADR 0011: point 8 holds for a for-each group; a together group's join hands its
branches' steps on to the run.
Amended on 2026-12-11 (#131): a for-each opens its branches from a fixed count as well as from a
list (see "Amendment").

Amends ADR 0004 (decisions 1 and 4, and the job limits under decision 3). Owner, 2026-12-01.
Evidence: the PoC of #12 (Jido `14424fe4`, Ash 3.38.1, AshOban 0.10.3, Oban 2.24.2, PostgreSQL 16)
and the handoff `docs/handoffs/2026-12-01-engine-branches.md`.

## Why

A "together" or "for each" group runs many chains side by side and joins them. Three things had
to be decided: who runs the branches, how the join counts them without a race, and what a piece
costs when there are a thousand.

- Jido's Flow `map` runs 1000 items in under a second, but it saves once for the whole map, its
  body cannot wait, it has no "wait for a count, cancel the rest", it lives in one job on one node,
  and it leaves no rows for the pages.
- Counting siblings after a branch's own update loses the wake under READ COMMITTED (each sees
  only itself). Locking the branch row first and the gate second deadlocks whenever a gate closes
  early while others finish (measured: 6 of 8 finishers got `40P01`).
- A for-each of 1000 items with each step as its own Durable execution took 102 s, 230 queries per
  item and left 38,000 rows. About 43 s of that was our setup (no `opentelemetry_api`, a small test
  pool), and the rows were ours to delete. One Durable execution per 50 items, a `map` per step,
  took 1.6 s and 3.5 queries per item.

## The decision

1. **A branch is a row.** `Branch` (one per step of a together group, one per item of a for-each)
   has its own cursor and its own AshOban job on the `automation_branches` queue. Its gate is the
   fan-out's `StepRun`, with counters. Jido stays the runner of one piece, never the scheduler of
   a group.
2. **The join is an atomic count under the gate's row lock, taken first.** `Branch :finish` locks
   the gate (`FOR NO KEY UPDATE`), ends its own row, and the gate counts it in the same transaction
   (`:branch_ended`, inline). The finisher that meets the rule closes the gate, skips the open
   branches and wakes the run through `:wait_ended`. Lock order is gate, then branch rows, then
   the run; a listener that would break it (closing a gate's waits, cancelling a run's gates) is
   delivered after commit by `AshOban.Signals`.
3. **The join's rules.** `count` counts successes. Under `fail` (the default) the first failure
   closes the gate as failed; under `continue` the gate closes when `count` branches succeeded or
   when every branch has ended, and it hands every entry on.
4. **Every step stays a Durable execution** (ADR 0004 holds). Jido's records of a run are deleted
   once the run has ended, from the ids its `StepRun` rows keep; nothing starts a piece of an
   ended run, so nothing runs twice. `opentelemetry_api` is a dependency, so Jido stops searching
   the code path for it on every checkpoint.
5. **Two lanes for a for-each.** An item that may wait (a step type that waits, or a step with
   retries) is its own branch with Durable per step. A body that cannot wait runs in chunks of 50
   items: one branch per chunk, one Durable execution per step running a `map` over the chunk.
   A crash repeats at most one step of one chunk, so a body with a step that must not repeat
   (`repeat: :unsafe`) takes a branch per item too (2026-12-23); the count rule is checked between chunks.
6. **Branches in flight are bounded:** a window per gate (`limits.max_parallel`), a cap on items
   (`limits.max_items`) and, for a workflow that has one, a step budget checked at the fan-out
   (`limits.max_steps`). With none, the run's own line may make 1,000 step runs, so a loop that
   never ends stops, and a list is held by the items limit alone (2026-12-23, #347).
7. **A step may run as long as its workflow allows, and Lifeline never runs it twice.** A
   workflow sets how long one step may run (`limits.step_seconds`, empty for no limit). The
   engine's job beats while it runs: it moves its Oban job's `attempted_at` forward, so Oban's
   Lifeline, which rescues by that time alone, leaves a live job alone and rescues it only after
   its node has died.
8. **Outputs stay on the branch rows.** The run keeps a reference at the join step, resolved to
   the merged list when a later step reads it. (ADR 0011: a together group's join also puts its
   branches' steps among the run's.)

## Consequences

- Effectively once, as ADR 0003 and 0004: a step with an effect sends its stable key, which
  inside a branch is `run:g<gate visit>:<branch key>:<step>:<visit>`.
- The delete of Durable records calls Jido's public `Jido.Durable.delete/2` (agentjido/jido#597,
  amended 2026-12-18, #187), behind one module (`MishkaAutomation.Engine.DurableCleanup`); no
  Jido internal is left.
- One hot row per gate: every branch end takes its lock for one short transaction. A sharded
  counter is the next step if a group ever needs more.
- The beat writes the Oban jobs table, which Oban OSS has no call for; it is one `UPDATE` by the
  job's id through `Oban.Repo`, the way `Oban.Lifeline` writes it.
- Not built: groups inside groups, and a group retried as a whole (#33).

## Amendment (2026-12-11, #131)

A for-each step may run a fixed number of times with no list (`times` in its settings, the
group's `rules.times`): the gate opens one branch per count, each branch's item 1 up to the count
and its index 0 up, as if it went through the list `[1, …, times]`. Nothing else changes: the same
gate counts the branches, the same join keeps one answer per branch in order, and the same items
limit holds (a count above it is a problem of the draft, `Workflow.Draft`). It is the tool for
independent runs; a loop is the tool for runs that build on each other.

Amended by ADR 0017 (2026-12-11): point 4 (every step stays a Durable execution) holds for durable
runs only; a memory run's steps are calls of their step types inside the run's own task.
