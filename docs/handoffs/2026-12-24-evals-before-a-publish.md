# Handoff: the examples before a publish (#332, 2026-12-24)

Stage 5 of the plan on #25, after [examples from runs](2026-12-24-evals-from-runs.md). Decisions: ADR
0064. For a plugin's author: `docs/evals-plugins.md`, "A gate" and "A subject whose steps ask a model".

## What is built

- **What changed**: `Evals.Publish.changed/2` (no query) and `AI.Evals.Fingerprint` (what each step's model is
  sent), through the optional callback `Evals.Subject.fingerprints/2`.
- **Where a draft stands**: `Evals.Publish.look/1`; `asking/1` is what "Try its examples" asks
  (`EvalSuite :ask` with `draft`), `refusal/3` what a publish answers, `kept/2` what its version keeps
  (`Version.evals`).
- **The run**: `Evals.Runner`, "A publish": the live version first (`baseline`), then the draft (`publish`),
  in one job; `Evals.Beside` finds the live version's answers. Both end as `:apart`; `EvalRun :published`
  makes the draft's its suite's own.
- **The gates**: `publish.must_pass`, `publish.proven_drop`, `publish.checked`, `publish.looks_worse`; the
  report `publish` counts the pairs.
- **The page**: `MishkaAutomationWeb.Evals.PublishCheck`, in the builder's publish window and in the drawer of
  a workflow that was never published; the pill in Versions; `?run=` on a suite's page opens a run; "Out
  of date" beside a suite's pill when what it tested changed since.
- `Workflow :publish` and `:go_live` take `unchecked` and `anyway`; `:restore` waits for nothing.

## For who comes next

- The verdict of a run is `Evals.Publish.verdict/2`: Learning's "Eval" dot reads it.
- `EvalSuite.stops` set to "Nothing, it warns" lowers a stop to a warning.
- A skill's new version and a model change use the same runs: #334.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: `evals` on the versions, `through` on the eval results.
