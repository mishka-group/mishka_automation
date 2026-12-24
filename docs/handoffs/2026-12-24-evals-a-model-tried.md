# Handoff: a model tried before it is used (#334, 2026-12-24)

Stage 7 of the plan on #25, after [the examples before a publish](2026-12-24-evals-before-a-publish.md).
Decisions: ADR 0068. For a plugin's author: `docs/evals-plugins.md`, `with_tried/3`.

## What is built

- **Why a run ran**: `Evals.Why` names the runs that try something (`publish`, `model`, `skill`) and those
  that are no result of their suite (`is_tried/1`, `is_aside/1`), in one place for the runner, the gates,
  the reports and the pages.
- **A trial of one suite**: `EvalSuite :ask` with `model` (and `job`). `Evals.OnModel.asking/3` works out what
  is tried, `AI.Evals.Tried` puts the model into the draft, the runner does the rest as for a publish.
- **A trial of many**: `EvalFullRun :try_model` with the suites, one case in five or all, and one cap. It is
  no full run: `:newest` leaves it out, `:newest_trial` reads it.
- **The Models tab** of a workflow's suite (`Evals.ModelsTab`): `OnModel.table/2`, "Try it now", "Use it"
  (`OnModel.take/3` writes the draft).
- **"Try a model before you switch"** on Evals (`Evals.Parts.models/1`): `OnModel.matrix/2`, the window
  (`Evals.Page.TrialForm`), the strip while it runs, Stop, what it gave.
- **"Try it first"** beside a job of the settings whose model was picked and not saved.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: `asked_for` on the full runs.
