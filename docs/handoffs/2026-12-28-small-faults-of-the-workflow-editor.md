# Handoff: small faults of the workflow editor

2026-12-28. Found while the editor's guide was written.

- **Done**:
  - A loop's card says "then fails the run" when that is its end (`Builder.PipeRail.describe/2`, `at_cap`).
  - One rule for a loop's cap, `PipeKind.Loop.capped/1`: the Pipe tab, a card's − and +, "Add a loop" and the assistant's
    ops ask it. "Add a loop" had its own, 2 to 5. A new loop starts with `Settings.Defaults.loop_runs/0` runs.
  - A step's Logs count their first page, and say so once there are more tries. "Cost a run" is gone: a `StepRun` holds no
    cost, and to read it from the usage would be a query of its own on every opening.
  - The window that removes a start names the Audit, not a "Checks tab".
  - `FormWindow.RemoveStart` carries `data-pb-modal`, a form opened from the rail `data-pb-over`: the marks that keep the
    builder's keys off the canvas behind them.
- **Looked at, right as it is**: the note under a workflow's run time limit when its own limit is 0. The run ends at the
  site's limit, as the engine does (`Settings.Defaults.run_limit/2`).
- **Checks**: `builder_edits_test.exs`, `builder/pipe_rail_test.exs`, `builder/step_logs_test.exs`, `builder/starts_test.exs`,
  `builder/value_pick_test.exs`. Not opened in a browser.
- **Files for agents**: `CHANGELOG.md` updated. `GLOSSARY.md`, `FRICTION.md`, `TODO.md`, `usage-rules.md` and an ADR are not
  needed.
- **Next**: the released builder knows `data-pb-modal` for Escape only. The other keys are held with the builder of
  mishka-group/mishka_cms_builder#121.
- **Questions for the owner**: none.
