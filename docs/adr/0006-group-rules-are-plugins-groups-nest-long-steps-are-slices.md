# 6. A group's rules are plugins, groups nest, and a long step is checkpointed slices

Amends ADR 0005 (point 7, and its "Not built" line). Owner, 2026-12-01, on Fable's group
settings plan; the six open questions are built with the recommended answers, each one a default
or an option that is one change away.

## Why

ADR 0005 fixed how branches run. It left three things: the rules a person sets on a group (what a
failure does, when a group is done, a retry, a fallback, limits), groups inside groups, and how a
step longer than one job stays safe from Oban's Lifeline. Its answer to the last one, a job that
"beats" by moving `attempted_at` in Oban's own table, writes a table Oban owns with no Oban call
for it; the owner chose checkpoints.

## The decision

1. **A group is still only a picture.** `Draft.compile/1` turns every group rule into plain steps,
   their settings and edges; the engine never learns the word "group". The engine gains one edge
   field (`exhausted_to`, where a loop at its cap goes), one step answer (`continue`, a
   checkpoint), nested gates and deadlines.
2. **Modes, join rules, failure rules and fallbacks are plugins.** Each is a behaviour with a
   registry: the core list first, then a mishka_installer event (`automation:group_modes`,
   `automation:join_rules`, `automation:failure_rules`, `automation:fallbacks`); the first key
   wins. Defaults and ceilings come from one module, `MishkaAutomation.Settings.Defaults`, which reads the
   app config and the `automation:limits` event. Another extension builds, checks, runs and draws
   a workflow through the same public calls the builder uses.
3. **The gate stores rule keys, not an enum.** Join and failure rules run inside the gate's
   transaction, so they are pure: four counts and their options in, a decision out. A rule turned
   off mid-run falls back to `all` / `fail` and says so on telemetry.
4. **Defaults are frozen at publish; ceilings are checked at publish and clamped at run time.** A
   version keeps meaning what it meant on the day it was published; lowering a ceiling never makes
   an old version stop building.
5. **A group retry is a capped loop through one shared made step**, then a fallback (`pipe`,
   `ask`, `carry_on`, `fail`). A retried together or for-each group runs only what did not
   succeed by default.
6. **A group may sit inside a group.** A branch that meets a fan-out opens its own gate and waits
   at its join. One transaction locks at most one gate, first; then that gate's branch rows; then
   one row above. Work that goes down runs after commit.
7. **A long step is many short jobs.** A step returns a checkpoint and is called again; each call
   is its own Durable run. A job yields before a step that would not fit in what is left of it.
   Every Automation trigger shares one job timeout, and a boot check refuses limits that would let
   a job outlive Lifeline. One unbroken call is held to `attempt_max_seconds` (20 minutes).
8. **A run's Durable records are deleted once it has ended,** through
   `Jido.Persistence.ContinuationStore.collect/3`, a Jido internal behind one module of ours
   (`MishkaAutomation.Engine.DurableCleanup`), with a test that fails when that call changes. A
   public call is asked upstream.

## Consequences

- An in-order group's retry starts the stage over: a step with an outside effect that succeeded
  runs again with a new visit key. Publishing warns when such a group holds a permanent step.
- Nesting multiplies rows: `limits.max_branches` bounds one run, beside `max_items` per list.
- Slices do not count toward `max_steps`; the step's own time, the run's time and its cost bound
  them.
