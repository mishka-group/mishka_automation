# Handoff: one runner for every eval suite (#328, 2026-12-23)

The plan is the last long comment on #25; this is its first stage. Decisions: ADR 0051. For a
plugin's author: `docs/evals-plugins.md`.

## What is built

- **The runner** (`MishkaAutomation.Evals.Runner`): tries side by side with a time limit each, results
  written 20 at a time, work in slices, a restart that goes on where it was, a stop by a person,
  reuse of results that cannot have changed, the comparison, the cost.
- **Five slots** as plugin kinds: `eval_subjects`, `eval_sources`, `checks`, `eval_reports`,
  `eval_gates`. Knowledge's five are in `lib/mishka_automation/knowledge/eval/`; `OutsideShop` in the
  test support adds one of each from outside.
- **The rows** (`EvalSuite`, `EvalCase`, `EvalRun`, `EvalResult`): no column of a part. A result has
  `state` beside `change`, its verdicts with the versions of their checks, its tries with their
  outcomes, its cost, and what it was compared with or reused from.
- **The numbers and their words**: `Evals.Numbers` (Wilson, exact McNemar), `Evals.Comparison`,
  `Evals.Sentences`.
- **Permissions**: `…:automation:evals` reads the suites and how their runs went, `…:evals:write`
  changes and runs them; examples and results also need the part's own permission
  (`Checks.EvalReach`).
- **Retention**: "Keep eval results for" is obeyed by a nightly job.
- **The page** of Knowledge's suite stays where it was, with "n of m pass", the range and the
  comparison in words, "No result", and Stop the run.
- **Test kit**: `Test.Evals`, `Test.CheckCase`.

## A host that updates

Its old suites have columns that are gone, and the package has no release: delete the rows of
`mishka_automation_eval_suites` (their cases, runs and results go with them), run
`mix ash.codegen`, answer **no** to each "Are you renaming", run `mix ash.migrate`, seed again. The
four new permission names are made the next time Automation is provisioned.

## For the next stages

- #329: a list of suites reads `Evals.parts/2` and the subjects' `suite/0`; the page's gate is still
  Knowledge's own permission until the Evals area exists.
- #330: a workflow's subject answers `{:no_result, …}` or `{:stop, …}` for what could not run; its
  key is `EvalSuite.subject`, and `kind` tells a part's suite from a workflow's.
- #332: `Evals.ask/4` takes what to try (`asked_for`) and a gate reads it; `must` is kept on each
  expected check and in each verdict, and a "must" that fails already fails its example. What a
  must-pass stops at a publish is that stage's.
- #333: a judge is a `Grader` of `kind: :judge`; `cost` and `ms` are on every verdict.
- #334: "Keep a removed eval case for" is saved and not obeyed yet (TODO.md).

## Open

- A look in Chrome as a master and as a site admin (the list is on #328).
