# 2026-12-01: together and for-each groups run as branches (#12, join parts)

Branch `feat/stage-0-ground-work`. Read ADR 0005 and 0006 first; they say why. The plans this
built from (PoC, `PLAN.md`, `DURABLE.md`, `GROUP-SETTINGS.md`) were scratch files and are not in
the repo.

## Done

- **Rows.** `Branch` (one per step of a together group or item of a for-each: its own cursor,
  scope `run:g<visit>:<key>`, `parent_id`, `depth`, `deadline_at`). The fan-out's `StepRun` is
  the gate: total, needed, window, `join` and `on_failure` rule keys, `rule_options`, counts,
  `closed_as`, `closed_reason`. `branch_id` on `StepRun` and `Wait`.
- **The gate.** `Branch :finish` locks the gate first (`Changes.LockGate`), ends only from ready
  or running, emits `:branch_ended`; `StepRun :count_branch` adds atomically and asks the rules
  (`Changes.CloseGate.decide/2`): close as failed or succeeded, or `:slot_freed` (next pending
  branch). `:close_gate` skips the open branches and their step runs (`:gate_closed`) and wakes
  the run at the join (`:wait_ended`, `Changes.WakeJoin`).
- **Rules are plugins.** `GroupMode`, `JoinRule`, `FailureRule` behaviours; `Plugins` finds the
  core's then `automation:group_modes | join_rules | failure_rules`. `Workflow.Parts` is the
  public toolkit modes compile with. `Defaults` (app config plus `automation:limits`) and
  `Workflow.GroupRules` fill a group's rules, frozen into the made join step at publish;
  ceilings checked at publish, clamped at run time.
- **The walker.** `Engine.Walk` (callbacks: `check`, `own`, `given`, `place`, `progress!`,
  `asked`, `waiting`, `yielded`, `ended`) walks a run (`Engine.Advance`) and a branch
  (`Engine.Branches`). A loop at its cap follows `Edge.exhausted_to` (a pipe's `at_cap`).
- **Branches run.** At a fan-out the run opens the gate and the rows (window `max_parallel`,
  limits `max_items`, `max_steps` budget, `max_branches`), waits at the join; branch jobs run on
  `automation_branches`. The join keeps `%{"$branches" => gate_id, …}`; `Engine.Data.resolve/2`
  gives later steps the merged list. Waits and retries inside a branch (`:branch_wait_ended`,
  `Branch :wake`, `Run :ask`). Cancel closes gates after commit (`StepRun :cancel_gate`) and
  their waits (`Wait :close` on `:gate_closed`); a branch checks its run before each step.
- **Durable.** `opentelemetry_api`; an ended run's records are deleted by `Run :forget_pieces`
  through `Engine.DurableCleanup` (Jido's internal `ContinuationStore.register/4` and
  `collect/3`, owner's word; a test fails when they change).
- **Job limits.** `Engine.Limits`: one `job_timeout_seconds` for every trigger (Run's 1 hour is
  gone), one attempt held to `attempt_max_seconds`, a job yields before a step that would not
  fit, and refuses to start when the times would outlive Lifeline (`deps/oban/lib/oban/lifeline.ex`,
  `Oban.Engines.Basic.rescue_jobs/3`: rescue by `attempted_at` only).
- The engine's refusal of `fan_out` / `for_each` is gone; its FRICTION row is closed.

## Checks

- `mix ci` green at every commit. Race test (sandbox off, 8 finishers, count 2 and the fail
  rule): 301 runs with `--repeat-until-failure 300`, no `40P01`.
- The 1000-item benchmark: `test/mishka_automation/engine/scale_test.exs` (tag `:scale`; how to
  run is in its moduledoc). Locally (8-core Mac, Postgres 16, pool 40, both queues at 10):
  1000 items of `get` then `save`, every step a Durable piece: **52.5 s, 233.6 queries per item,
  38,000 Durable rows after the run, 0 after `:forget_pieces`, every step called once.** The
  chunk lane (not built) is what would cut the queries per item.
- The suite's migrations folder was regenerated with `mix ash.codegen setup` after two
  generated migrations collided on the name `ci` (the folder is gitignored; CI makes it fresh).

## Done in the second part (GROUP-SETTINGS G4–G9, the chunk lane)

- **G4 group retry.** `rules.retry` (`times`, `only: failed | all`, `then`); fallbacks are
  plugins on `automation:fallbacks` (`Fallback`, core `pipe`, `carry_on`, `fail`). A group with a
  retry or a non-default fallback compiles one made `caught` step: a loop back to its entry capped
  at `retry.times`, whose `exhausted_to` is the fallback's entry. A retried together or for-each
  group keeps what succeeded (written as succeeded when the new gate opens).
- **A stale-write fix found on the way:** the walker's `progress!/1` now returns the row it wrote,
  and a run's job that progressed writes its end over that row (Ash writes only what differs from
  the row it loaded, so a cursor that left a step and came back to it stayed where progress left).
- **G5 `ask`.** `StepTypes.Recover` (again / carry_on / stop), the project's publishers, 72 hours
  (both defaults of `Fallbacks.Ask`); again is capped at the loop ceiling.
- **G6/G7 nesting.** `Group.parent` / `place`, bottom-up compile on `Parts` links; a branch opens
  its own gate (`branch_id`), its children (`parent_id`, `depth`), parks and is woken by
  `:inner_gate_closed`; a closing gate cancels the gates under it after commit.
- **G8 deadlines.** Run (`max_run_seconds`, `0` = none), gate (`time_limit_seconds`), branch (the
  nearest). Checked before each step with no query; attempts and waits end by it; a timed-out gate
  closes as succeeded under carry on and failed under stop, and is never retried.
- **G9 slices.** A step answers `continue`; each call its own Durable execution (`:s<n>`); the
  step run keeps checkpoint, calls and time; the step's limit counts all calls.
- **Chunk lane.** `Engine.Chunks`: 50 items per branch, one Durable `map` per step. A step type
  declares `waits: true` when it may wait; `rules.lane: item` keeps one branch per item.
- **Cancel race test** (sandbox off, cancel while eight finishers close the gate) and **late
  pieces**: a branch job that stops because its run ended asks the run to delete its Durable
  records once more (`Run :forget_again`).

## Benchmark (1000 items, get then save, every step Durable, pool 40, queues at 10)

| Lane | Wall | Queries per item | Durable rows after the run | After `:forget_pieces` |
|---|---|---|---|---|
| chunk (`auto`) | 30.9 s | **5.4** | 760 | 0 |
| one branch per item (`item`) | 73.6 s | 234.2 | 38,000 | 0 |

Every step ran once in both. `AUTOMATION_SCALE=1 AUTOMATION_POOL=40 AUTOMATION_SCALE_LANE=auto|item mix test test/mishka_automation/engine/scale_test.exs --include scale`.

## Still not built

- [ ] G10, the builder's Group tab (comes with Automation's builder parts).
- [x] An in-order group's `continue` failure rule: `error` edges from each member to the next.
- [x] A publish warning (`Draft.warnings/1`, in `draft_problems` with `"warning" => true`) for a
      retried in-order group that holds a `:permanent` step.
- [x] `MishkaAutomation.Test.PluginCase`: one `use` line runs a group mode's, join rule's,
      failure rule's or fallback's contract; every core module runs it.
- [x] A crash between two checkpointed calls replays no call (`slices_test.exs`).
- [ ] Whether a person's waiting time counts against `max_run_seconds` (one day by default):
      asked of the owner; today it does.

## Questions for the owner

- The six of GROUP-SETTINGS section 9 are built with the recommended answers, each a default or
  an option: a retry reruns only what failed (`retry.only: all` for all); the card goes to the
  project's publishers and expires after 72 hours (`Fallbacks.Ask`); a timed-out group under
  carry on hands on what it has; no single call over 20 minutes (`attempt_max_seconds`); depth
  3/5, branches 5000/100k, loop cap 2/5/100 (`Defaults`); no settings page, only
  `automation:limits`.
- The step time limit is `limits.step_seconds` (0 = no limit, empty = 300 s), a step's own
  `timeout_seconds` first (owner, kept as built).
- A run's default limit `max_run_seconds` (one day) now also ends a person's card: a workflow
  that waits longer for people needs a longer limit or `0`.
