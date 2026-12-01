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

## Not built (GROUP-SETTINGS order)

- [ ] G4 group retry (`caught` step, `retry.times/only/then`, fallbacks `pipe/carry_on/fail`),
      G5 the `ask` fallback (`recover` step type), the `automation:fallbacks` event.
- [ ] G6/G7 groups inside groups (`Group.parent/place`, `Branch :fan_out`, nested lock test).
      Today a fan-out met inside a branch fails that branch with a sentence.
- [ ] G8 deadlines (`deadline_at` columns exist; nothing writes or checks them yet;
      `max_run_seconds` still unenforced).
- [ ] G9 checkpointed slices (a step answering `continue`, `StepRun :slice`); the `slices`,
      `checkpoint`, `run_ms` columns exist.
- [ ] The chunk lane (ADR 0005 point 5): a for-each body that cannot wait in chunks of 50.
- [ ] G10 the builder's Group tab (another agent's repo).
- [ ] The sandbox-off test of a cancel at the moment a branch closes its gate.
- [ ] Comments on #12 and #33 with the decisions; an upstream issue for a public Jido delete.

## Questions for the owner

- The six of GROUP-SETTINGS section 9 are built with the recommended answers where built at all
  (count of successes, no single call over 20 minutes, loop cap 2/5/100, no settings page).
