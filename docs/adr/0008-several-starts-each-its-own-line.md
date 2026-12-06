# 8. Several starts, each its own line

Plan #96 (2026-12-06), stages #97 to #104.

## Why

A workflow could keep several triggers, but every one started the same line at its first step.
The owner wanted each trigger to run its own steps and, when it needs to, go on in another
trigger's line at a later step (trigger 2 runs A, B, C, then goes on at step 5 of trigger 1's
line). Two fires at the same instant must both run, each run on its own.

## The decision

1. **A start is a trigger and the top-level group it starts in.** The draft's `triggers` list
   keeps them; the first is the main start (`trigger`), each other one carries `key` and `group`.
   A run records its `start_key`, and `trigger.start` and `trigger.type` are readable by steps.
2. **A line is what a start reaches along its pipes** (`Draft.lines/1`), leaving out pipes of the
   `meet` kind (`PipeKind.Meet`). A pipe across lines is always a meet. It leaves a line's last
   group, and a line meets another at most once. The run goes on in the other line without
   waiting: a meet is not a join.
3. **Reads are checked per start** (rule `line_read`). A step reached from start S may read
   `steps.X` only when X is in S's line, found by reachability per start; no dominator tree is
   built.
4. **A site caps its starts** (`automation.groups.max_starts`, default 5, ceiling 20), checked when
   a draft is made into a definition.
5. **Runs stay isolated and the per-workflow cap queues, not skips.** A fire takes the
   workflow's advisory lock and counts its free slots (`max_parallel_runs`). With none free, the
   run is `:held`. The `:run_ended` signal and a five-minute sweep release the oldest held runs.
   A run started by hand waits the same way (owner, 2026-12-06); sandbox runs never count. The
   Oban queue concurrency is a separate, per-node limit.
6. **Jido stays the step runner, not the scheduler.** Jido v3's Flow has one input and joins that
   wait for all inputs, and it has no per-flow cap or queue. Durable runs keep their Jido + Oban
   shape (ADR 0004).
7. **The builder marks where lines meet** through the builder's optional `marks/2` callback
   (`MishkaCmsCore.Builder.Kind.Document`). The builder asks for marks only when the document
   changes.

## Consequences

- Adding or removing a start is one undo step. A start another line meets into names those lines
  before it is removed.
- A text template that mentions `steps.X` is not yet checked by `line_read`; only path rules and
  for-each lists are.
- A meet has no Audit fix button yet.
