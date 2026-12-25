# Handoff: the Evals page (#329, #253, 2026-12-23)

The plan is the last long comment on #25; this is its second stage, after
[the runner](2026-12-23-evals-runner.md). Decisions: ADR 0082. For a plugin's author:
`docs/evals-plugins.md`, "Its row on the Evals page".

## What is built

- **The page** `/automation/evals` (`Live.Admin.Dashboard.Evals.Index`, `Evals.Parts`,
  `Templates.EvalSuites`): the tiles and their drawers, the strip of the latest or the full run, the
  table with its views and search, "New suite", "Run every suite" and its stop, "When they run" and
  the night's hour, what got worse, the card for a plugin developer.
- **The rows make themselves**: `Evals.Provide.missing/1`, asked once the page is connected. A row is
  a suite of a subject, of a workflow with an AI step (`AI.Evals.Workflow`, `workflow.steps`), or one
  a person made (`EvalSuite :make`).
- **The numbers**: `Evals.Overview` (`numbers/1` is five reads whatever the site holds, `sums/2` is one
  for a pill). `Evals.Words` says them.
- **A full run**: `EvalFullRun` with `Evals.FullRuns`, one suite after the other; the night is
  `Evals.Night`.
- **The pills**: Workflows and the Library draw `Evals.Pill`; Knowledge keeps its own.
- **Knowledge's suite moved** (#253): same rows, runs, queue, event, span and test kit. The suite page
  opens by an id or a part's name.
- **The switch** `:evals` of `Settings.Features` is on; off, the pages, the menu entry and the pills go.

- **A run that could not run** is not hidden behind the last good one: the suite's `could_not` is why
  its newest run failed, so its row says "Not checked", it stands first and is in no share, and its
  page says the reason with one button, the subject's `remedy/1` or "Run it again". A run's drawer
  counts only what was tried.
- **A case names its notes**: a check's `names/2`, as the reader may read them.
- **Each state with no key**: the seed makes three sample suites of `Dev.EvalStandIn`, two seconds a
  case: one to watch and stop, one below its bar that gets worse on its second run, one that cannot
  finish. A production build does not have the stand-in.

## Proven on real answers

No shipped suite sends a prompt yet (a workflow's is #330's), so a throwaway subject did: 30 ordinary
messages of a publishing site's inbox, each asked three times a run and sorted to one of four desks,
on `deepseek-v4.1-flash`. 17 runs, 1,530 calls, all answered.

| The change | The page said |
|---|---|
| None, the same prompt again | "No example changed." or "1 got worse, 0 got better. That can be luck." |
| One sentence reworded | "No example changed." |
| One house rule more (23 of 30) | "3 got better, 0 got worse. It looks better, but 30 examples cannot prove it." |
| All the house rules (30 of 30) | "7 got better, 0 got worse. That is unlikely to be luck." |
| The rules taken away (21 of 30) | "9 got worse, 0 got better. That is unlikely to be luck." |

Each run's cost was the sum of its 90 usage rows to the last digit ($0.0037 to $0.0047), and its time
the time it took (33 to 45 seconds). It is OpenCode's own list price too, but for two runs with one
answer read from the cache, which are counted at the full price and so $0.00004 higher.

It found two things, both fixed: a model answer's plain-number cost made every example "no result",
and one unsteady example read "It looks better" with nothing changed. This model is steady (at most 2
of 30 changed between tries); a wobblier one would test the last sentence harder.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: a table for the full runs, new columns on the suites and
the runs. Nothing is deleted and nothing is asked.

## For the next stage (#330)

- `AI.Evals.Workflow` is the subject to finish: `prepare/2` and `outcome/2` say "Its examples cannot
  run yet." It has no `case_form`, so "Add a case" is pale; give it one and the suite page, the
  empty strip and the table work with no other change.
- The suite page takes a case's form from the subject and hands it the suite, so a workflow's start
  form can be drawn from it.
- One workflow's tab "Checks and evals" reads `workflow/sample.ex` still. Its suite is the row whose
  `workflow_id` is the workflow's, and `Evals.Words` has its words.
- "A cap on what a run costs" is a pale row of "New suite" (`Evals.Page.SuiteForm`, `cap`).
- `EvalSuite :make` refuses a subject with `step_types/0`: a workflow has one suite.

## Open

- A look in Chrome as a master and as a site admin (the list is on #329).
- What is pale and why: `TODO.md`, "Pale on the Evals page".
