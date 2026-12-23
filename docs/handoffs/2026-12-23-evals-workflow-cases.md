# Handoff: a workflow's eval cases (#330, 2026-12-23)

Stage 3 of the plan on #25, after [the Evals page](2026-12-23-evals-page.md). Decisions: ADR 0060. For
a plugin's author: `docs/evals-plugins.md`, "A step type in a workflow's case".

## What is built

- **A trial**: `Evals.Trial` (the copy, one try, what is kept), `Engine.Trial` (what answers a step),
  `Run :try_example`. The subject is `AI.Evals.Workflow` (`workflow.steps`).
- **The dry check**: `StepType.DryCheck`, `Tools.DryCheck` (an Ash action asked and not run), and the
  check that reads it, `Evals.Check.Accepts`, which every case has.
- **The rules** in `Evals.Check.*`: a value, holds, holds none, one of, a length, the fields it
  promised, whether a step would run.
- **Money**: usage kind `:eval`, `EvalSuite.cap` and `tries`, the night's own cap (`Evals.Night`),
  `Evals.at_most/1` ("A run costs at most"), `AI.WorstCase` and `AI.Evals.Worst` for the sums.
- **The pages**: "Add a case" draws the workflow's own start form with the rules under it
  (`Evals.Page.WorkflowCaseForm`, `RuleRows`), the case's drawer lists each try and each check
  (`Evals.CaseDrawer`) with "Run it again" and "Fetch it again", the settings hold tries, cap and "Its
  cases as a file" (`Evals.CasesFile`, `Evals.Page.ImportForm`).
- **The workflow's own page**: `Workflow.Proof` reads the suite for the tab "Checks and evals", the
  Proof card and a draft's list. Checks on steps stay samples (#41), evals on a version too (#332).

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: `trial_of_id` and an empty `number` on the runs, `tries`
and `cap` on the suites, `cap` and `left_out` on their runs, `kept` on the cases. A suite that was
there gets a cap of half a dollar a run.

## Open

- What is pale and why: `TODO.md`, "Pale on the Evals page", and what an agent reads outside.
- The three transcripts of `test/fixtures/meetings` are cases of "Keep meeting notes" in
  `second_brain_recorded_test.exs`; a site gets them with the cases a template ships (#331).
