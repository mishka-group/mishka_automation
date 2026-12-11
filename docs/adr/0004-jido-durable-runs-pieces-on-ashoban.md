# 4. Jido.Durable runs each piece of a workflow; AshOban hosts it; Ash rows are the record

Supersedes ADR 0003. Owner, 2026-11-30. Amended by ADR 0005 (branches, deleting Durable records,
the chunk lane, a job's time limit).

## Why the decision changed

ADR 0003 built our own engine beside `Jido.Durable` and set jizoku aside until it had a Jido 3
branch. The author of Jido has since said that jizoku's functionality has moved into Jido core
as the `Jido.Durable` modules, and jizoku will be deprecated. Under hard rule 21 (the Jido
ecosystem first), `Jido.Durable` is then the durable layer to build on, not something to write
beside. Its long AI loop is durable too: Jido's ReAct reasoning checkpoints each turn, replays
finished tool calls and has a tool review step.

What ADR 0003 found is still true on Jido main (`14424fe4`), so the design works with it, not
around it:

- **No scheduler.** "Durable does not own a scheduler"; the application owns "storage,
  compatible code, and activation of known roots" (`lib/jido/durable.ex`,
  `examples/13_durable_execution`). A run left `:ready` after a crash waits for a host to resume
  it.
- **A waiting run needs the same code.** A paused execution resumes only on Flow and Action code
  with the same MD5; otherwise it stops with `:execution_definition_changed`
  (`guides/durability/recovery-and-effect-limits.md`). Proven again on main (PoC below): one
  change to a step's Action and a run waiting for approval can neither take the answer nor resume.
  A CMS updates its extensions while runs wait for days.
- **A Flow is acyclic.** Cycles are refused; a loop is a bounded `iterate`, whose body cannot wait.
  A workflow here loops back across steps and waits for people inside loops.
- **Its records are opaque.** One binary row per key; it cannot list executions or filter them by
  site. The pages, counts and policies need rows.
- **One operation at a time is node-local** (`:global.trans` on `[node()]`); two nodes resuming
  the same run both run its step.

## The decision

1. **A run is a chain of pieces.** A piece runs with `Jido.Durable.start/4` under a stable id,
   so starting it again returns its saved result instead of running it twice. Today a piece is
   one step (`run:step:visit:attempt`, `MishkaAutomation.Engine.Piece`): one fixed Flow runs
   `MishkaAutomation.Engine.Step`, which calls the step type by name, so a step type's code change
   never changes a piece's fingerprint, and branching stays the host's. A Jido `Choice` runs one
   action per option, not a branch of steps, so a longer piece could only be a chain of steps with
   one outcome each; that is an optimisation for later, not needed for correctness.
2. **Waits and loops are ours.** A wait is a `Wait` or `Decision` row; its answer, or its time,
   starts the next piece. A loop is the next piece started at its target with the visit count,
   checked against `max_visits`. No execution waits inside Jido across a deploy, so a code change
   never strands a waiting run; a piece in flight during a deploy is the only exposure, and the host
   retries it on the new code once it fails.
3. **AshOban is the host.** One trigger runs a run's next piece; Oban's uniqueness gives one worker
   per run across nodes. It schedules waits and timeouts, resumes a piece left `:ready` after a
   crash, and moves a `:failed` or `:uncertain` piece into the run's own state. Retries follow the
   step's policy (`max_attempts` in the piece's `exec_opts`).
4. **Ash rows are the record.** `Run`, `StepRun`, `Decision` and `Wait` are site rows with
   policies (`ProjectRole`), counters and PubSub. The same job writes them from
   `Jido.Durable.status/2` and `result/2` after each piece; if it crashes in between, Oban runs it
   again, `start/4` returns the saved result, and the rows are written then. Pages never read Jido
   records.
5. **Jido's records live in our Postgres.** `Jido.Persistence.Ecto` on the CMS repo, with its
   table owned by an Ash resource so `mix ash.codegen` makes it (rule: no hand-written
   migrations). Jido checks for plain `:binary` columns, so the resource uses a small Ash type whose
   `ecto_type/0` is `:binary`.
6. **One Jido instance for Automation.** Durable is reached only from the host job, never from a
   request, with ids it builds from a `Run` row it read under the site's policies. One instance per
   site (13 processes each, ADR 0003's spike) is not needed for that.
7. **Long AI tasks use Jido's durable ReAct** as one AI step type (#18); a tool review becomes a
   `Decision`. Whether a review that waits long has the same code-change exposure is checked with a
   PoC before #18 starts.

## Consequences

- Less of our own engine: no step-by-step checkpointing, no input receipts, no retry loop inside
  a piece. Ours is cutting the Definition into pieces, the host job and the rows.
- **Effectively once, not exactly once** (as ADR 0003). A step can run again after a crash; a step
  with an outside effect sends `run:step:visit` as its key (`StepType.Net` already does).
- A step's settings and its Action must be portable data, as Jido's store requires.
- **Measured cost (2026-11-30, Jido `14424fe4`, local Postgres):** one one-step piece makes 100
  queries (66 reads, 19 inserts, 15 updates of `mishka_automation_durable_records`) and takes about
  0.5 s, of which 82 ms is in the database; reading a finished piece again takes about 0.3 s. Fine
  for background runs of a few steps; worth raising upstream before runs of hundreds of steps or
  thousands of runs an hour.
- The jido pin moves to main in its own tested commit; the PoC ran on `14424fe4`.
- Ask upstream whether a waiting execution could resume on matching Action name and version
  (`Jido.Catalog` already maps `{id, vsn}` to modules) instead of MD5. If it can, a piece may span
  waits and this ADR is revisited.

## Amendment, 2026-12-11: a step harmless to repeat keeps no Durable record (#141)

A Durable record is what makes a repeat safe: the step's answer is saved, and starting the piece
again returns it. A step that changes nothing outside its run gains nothing from it and paid the
100 queries above. A step type now says what a repeat of it does (`repeat:` on
`MishkaAutomation.StepType`: `harmless`, `ours`, `keyed` or `unsafe`). A `harmless` step runs the
same Action with Jido's immediate executor (`Jido.Exec.run/4`) under
`MishkaAutomation.Engine.Steps`, with the same time limit and answers, and writes no Durable record.
Its log lines and its done line are one insert, and where the run or branch is gets written only
next to a step kept in a Durable record (the job's end writes it otherwise).

Measured cost (2026-12-11, `step_cost_test.exs`, local Postgres; queries per step, a run of six
less a run of one, over five):

| Step | Before | After |
|---|---|---|
| Write to the log (`flow.log`, harmless) | 107 (100 Durable) | 4 (record, started line, settle, log and done lines) |
| HTTP POST (kept in a Durable record) | 106 (100 Durable) | 106 |

Accepted: during a long harmless step the run page's current step stays at the last boundary, and a
job killed in a chain of harmless steps runs them again from there (each step run and line is still
written once, by its key). The Durable cost of a step with an effect is unchanged; a draft upstream
issue about it waits for the owner.

## Amendment, 2026-12-11: our own effects go through an outbox (#140)

A step can run twice (a retry, a crash after it acted), and Durable's saved answer never covers a
new attempt. Every step type with an effect now says what a repeat of it does (`repeat:`), and the
walker never retries an `unsafe` one. For effects the engine itself makes (a notification, a
signal) the step acts on nothing: it answers its effects, the engine writes them as rows of
`MishkaAutomation.Effect` with the step's settle (one transaction, once by the step's key) and a
job delivers each once. Such a step keeps no Durable record. A step with an outside effect sends
its key, and the guide "When a step runs twice" says what its receiver must do.

## Evidence

The PoC (`mix test` in a throwaway project on Jido `14424fe4`, Ash 3.38, AshPostgres, Postgres):

| Question | Result |
|---|---|
| Can an Ash resource own Jido's table? | Yes, with a plain-`:binary` Ash type; `ash_postgres.generate_migrations` made the table, a durable Flow completed and wrote 29 rows Ash reads. A resource with Ash's own `:binary` type is refused (`{:parameterized, Ash.Type.Binary.EctoType}`). |
| Does a run waiting inside Jido survive a code change? | No. After the step's Action is recompiled, `signal/5` and `resume/3` both return `{:error, :execution_definition_changed}`. |
| Do pieces that end before a wait survive it, and can a loop be a new piece? | Yes. The second visit ran on the changed code (`%{version: 2, visit: 2}`); starting the same piece id again returned its saved result. |

ADR 0003's spike (`engine-spike-b`, recorded on #11) still holds for crash recovery, terminal
`:failed`, `:uncertain` after a kill, and repeated side effects when two nodes resume one run.

Amended by ADR 0017 (2026-12-11): a step of a memory workflow is no Durable execution and keeps no
row; it is one call of its step type inside the run's own task.
