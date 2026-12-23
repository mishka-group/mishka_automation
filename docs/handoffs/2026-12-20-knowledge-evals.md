# Handoff: Knowledge stage #242, Knowledge evals (2026-12-20)

> Since #328 this suite runs on the generic runner: read [2026-12-23-evals-runner.md](2026-12-23-evals-runner.md).

The plan is #228 (`docs/knowledge.md`, "As built (#242)" under Accuracy; ADR 0037 point 7). This
stage is on `master`.

## What is built

- **Rows** in the shape of the Evals boards (#43, #69): `EvalSuite` (one per site and part,
  Knowledge's made on first ask), `EvalCase`, `EvalRun`, `EvalResult`. One suite per site with
  per-memory numbers, not a suite per memory (the brief said per memory; the issue says one).
- **Runs** (`Knowledge.Eval`): AshOban on `knowledge_eval`, one at a time per suite, debounced
  30 s. Asked by Run it now, `after_notes` new notes, a new space (the swap waits; under the bar it
  is held), a model just live, a settings change (checked at boot), and nightly. Read as the
  suite's reader through `Search.run/3` with `log: false`; words alone beside hybrid when an
  embedder is set. Span `[:mishka_cms, :automation_knowledge, :eval]`.
- **Plugin cases** on `"knowledge:eval:cases"`: held back, never edited, gone when unshipped.
- **Pages**: `/automation/evals/knowledge` (Cases with filters and search, Runs, Settings; case
  window, case and run drawers); Knowledge's "Evals: n of m pass" button.
- **Test kit**: `MishkaAutomation.Test.KnowledgeEval`.
- **Dev seed**: `Dev.EvalSamples`, 8 more site notes and 24 cases.

## Tests

`knowledge/eval_numbers_test.exs`, `eval_test.exs`, `eval_plugin_test.exs` (stub embedder: a
space under the bar is held, a passing one goes live), `eval_suite_page_test.exs` (master and site
admin), `dev_samples_test.exs` (the seed's suite), plus the updated `index_test`, `oban_queues_test`
and `admin_home_test`. Hub coverage and security review pass.

## Checked on :4030 (local-store)

Seeded suite: **23 of 24 pass, recall at three 96%, MRR 0.80** (words alone; "Agency sites" finds
its note at 4, behind the older pricing tables). Knowledge's button said the same. Added a case
("Backup restore test"), ran it: 24 of 25 and the button said 24 of 25; removed it (asked first),
ran again. Settings showed "reads as nobody yet" for a master reader; fixed in c20501df. As the
site admin (`qa-site-admin`): the same 23 of 24 on the button and the page, Settings says "a
master's account". No error in the server log or the console; the browser is signed in as the
master again.

## Open

- The Knowledge button does not follow a run while the page is open (TODO.md, #228).
- Cost is "Free"; judge graders, Models tab, Evals list: Stage 9 (#25).
- New routes need `mix compile --force` in the host (FRICTION).
