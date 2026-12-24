# Handoff: eval examples from runs and answers (#331, 2026-12-24)

Stage 4 of the plan on #25, after [a workflow's eval cases](2026-12-23-evals-workflow-cases.md).
Decisions: ADR 0062. For a plugin's author: `docs/evals-plugins.md`, "Examples from runs".

## What is built

- **Candidates**: `EvalCandidate` (a run that waits, copies nothing), `Evals.Candidates` (who offers
  them), the sources `workflow.runs` ("Read your runs") and `workflow.answers` (a refused or returned
  card, an approval a person changed, one approval in five picked at random, five a week).
- **Reading one**: `Evals.OfRun` (what the run holds, cleaned), `Evals.Keep` (it becomes an example),
  `Evals.Page.MarkForm`, the drawer `MishkaAutomationWeb.Evals.CandidateDrawer`, and "Wait for you" on
  the Cases tab (`Templates.EvalCandidates`).
- **Cleaning**: `Evals.Clean` and six cleaners in `Evals.Clean.*`, the plugin kind `:eval_cleaners`.
- **A check for each problem**: `Evals.Proposals`, `Evals.Page.CheckForm`, `EvalSuite :take_check`. A rule
  in a person's words is kept as `judge.written` and waits for the judge (#333).
- **Examples a template ships**: `Template.examples/0`, `Evals.FromTemplate`; "A URL to a draft" has
  five.
- **A card's "What was it?"**: the changes form names it as the reject form does; "fine, but not now"
  makes no candidate. A card is refused in one window on every page (Decisions, a run's page, a request
  to go up): `MishkaAutomationWeb.Decisions.RejectWindow`, so its kind is always asked.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: the table `mishka_automation_eval_candidates` and
`from_run_id` on the cases.
