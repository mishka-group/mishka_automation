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

## On a real model (2026-12-25)

30 inbox messages sorted to a desk, each marked "must pass", 3 tries each, on deepseek-v4.1-flash: 400 calls,
all answered, no run and no effect left on the site. Each new prompt was a draft tried before its publish
(#332).

| What ran | Passed | Against the live prompt | What the page says | Cost: run = usage rows | Provider's own list | Time: run / clock |
| --- | --- | --- | --- | --- | --- | --- |
| The first prompt, one sentence | 20 of 30, 2 unsteady | | "It is under its bar of 90%." | $0.00742 | $0.00738 | 236.3 s / 237.0 s |
| One house rule more | 23 of 30, 1 unsteady | 3 better, 27 the same | "It looks better, but 30 examples cannot prove it." | $0.00920 | $0.00913 | 224.7 s / 225.1 s |
| Six house rules | 29 of 30, 1 unsteady | 10 better, 19 the same, 1 worse | "That is unlikely to be luck." | $0.00958 | $0.00882 | 189.3 s / 189.8 s |
| The same rules in other words | 30 of 30 | 1 better, 29 the same | "1 is better. That can be luck." | $0.00874 | $0.00852 | 187.9 s / 188.7 s |
| Another suite: replies of at most 45 words | 5 of 10, 2 unsteady | | "2 are unsteady: they pass on some tries and not on others." | $0.00422 | $0.00422 | 53.2 s / 53.5 s |

- **Unsteady is real**: the first prompt ran four more times on the same examples and gave 20, 22, 20 and 20
  of 30, with 2, 0, 2 and 2 unsteady. One run is not enough to call a prompt better.
- **Better, and still refused**: the second prompt was better than the live one, but an example that must
  pass did not, so its publish was refused. The third and fourth went live.
- **The rows cost more than the provider lists** in lines 2 to 4: a cached token of an answer that was not
  streamed was counted twice on the OpenAI wire (`AI.Call`, fixed the same day). Counted once they cost
  $0.00916, $0.00919 and $0.00863; the rest is the lower price of a cached token, which a model's row holds.

## Open

- What is pale and why: `TODO.md`, "Pale on the Evals page", and what an agent reads outside.
- The three transcripts of `test/fixtures/meetings` are cases of "Keep meeting notes" in
  `second_brain_recorded_test.exs`; "Keep meeting notes" does not ship them to a site yet.
