# 3. The engine keeps its own rows; Jido.Durable is not used

**Superseded by ADR 0004** (2026-11-30): jizoku has moved into Jido core as `Jido.Durable`, so
Durable runs each piece of a workflow and AshOban hosts it. The findings below still hold and are
what ADR 0004 is built around.

The run engine of #11 is our own core on Ash rows and AshOban, as ADR 0001 says. Every step is a
Jido 3 Action. The record of a run is `Run`, `StepRun`, `Decision` and `Wait` rows, which the
Runs, One run, Decisions and Overview pages read directly. `Jido.Durable` and jizoku are not
used. The owner approved this on 2026-11-30, after an engine spike that tested both ways on the
same run (post, teaser, approval, send). The results and the comparison table are on #11.

## Why not Jido.Durable

Jido.Durable saves an agent's Flow at each step, so a long agent task survives a restart. It is
a save point for one agent, not a list of runs for an admin panel:

- Its record is opaque blobs (`jido_persistence_records`). The pages would need a second copy in
  rows, and in the spike that copy said "waiting" after a crash while the run had finished.
- It has no scheduler and no recovery scanner. After a crash the run stayed in `ready` until
  someone resumed it by hand. `failed` is final; `uncertain` stays stuck.
- Its fingerprint includes the md5 of each Action module, so any code change strands every
  waiting run (`flow/identity.ex`, `executable_digest`).
- Its lock is node-local (`:global.trans` on `[node()]`), and site isolation needs one Jido
  instance per site.
- It cannot write inside our Ash transaction.

Jizoku (agentjido) is close to this design, but it needs Jido 2.4. It also writes its own journal
tables with hand-written migrations. Its `partition:` option separates data but does not check
who may see it. Re-check it when a Jido 3 branch appears (`docs/agents/jido.md`).

## The shape

- **Core, `MishkaAutomation.Engine`.** It knows nothing about AI, pages or plugin names. It owns
  runs, step runs, waits, decisions, retries, timeouts, cancel, loops, branches, child steps and
  versions. A run is pinned to its `Version` row, never to a code fingerprint.
- **AshOban runs, retries and wakes steps.** One trigger runs every `StepRun` with
  `status == :ready`; timers and timed waits are scheduled jobs.
- **Step types are plugins.** A step type is a Jido 3 Action plus a guarded_struct settings shape,
  registered the way other mishka_installer plugins are. The first ones are basic (HTTP, health
  check, CMS action, delay, condition), human (approve, question) and AI.
- **The workflow definition is one nested guarded_struct.** Every way in goes through
  `Definition.builder/1` (`docs/agents/guarded-struct.md`).
- **A long AI task is a step with child steps, one per turn.** A crash resumes at the last finished
  turn. Each tool call carries the key `run:step:turn:call`. A tool review becomes a `Decision`.
  The agent's state is an Ash row (ash_jido). Cost, turn and time limits are checked after each
  turn.

Ideas taken from the two, and nothing copied: from jizoku, the step attempts, transitions,
approvals, replay, the explanation of why a run is stuck, and retention. From Jido.Durable, a
checkpoint at every step boundary, an operation key handed to each step, answers keyed so that a
repeat does nothing, and a `next_wake_at` for timed waits.

## Consequences

- **A step is effectively once, not exactly once.** A step can run again after a crash; the spike
  ran the send twice and stored it once. Every step type with an outside effect sends the stable
  key `run:step:visit`, or checks first. A channel that cannot de-duplicate can post twice if the
  crash lands at that moment, so such a step type may stop and ask a person instead.
- **A step left half-run by a dead node waits for Oban's Lifeline (`rescue_after`).** The host sets
  30 minutes for every queue, so the automation queue needs its own, shorter setting.
- **Every resource carries `site_id`** under Ash attribute multitenancy. Reads and writes go
  through Ash, never plain Ecto.
- **The engine could become its own package**, but only once a second project needs it.
