# Handoff: Compare models (#261, 2026-12-21)

A stage of Stage 2 (plan: the "Build plan (2026-12-21)" comment on #18), after the one-call AI
steps (#259). Built beside #260 (`ai.agent`), #262 (skills), #263, #267 and the #268 fix lane.

## What is real now

- **`ai.compare`** (Compare models, `MishkaAutomation.AI.StepType.Compare`), the fourth step type
  of `MishkaAutomation.AI.Hooks.StepTypes`. Settings, outcomes and output: `docs/ai.md`
  "Compare models (#261)".
- **`MishkaAutomation.AI.Judge`**: the judge's job (`judge`), `apart/2` (the judge's model and
  fallback against every candidate's, two queries), `order/2` (the stable shuffle), `system/1`,
  `messages/3`, `schema/1`, `checked/2` and the typed `Judge.Verdict`. #43's judge graders reuse
  it.
- **`c:MishkaAutomation.StepType.check_site/2`**: a new optional callback, a step type's rules on
  the site's rows, asked by `Workflow.Draft.definition/3` once the definition builds for a site
  (publish, the Builder's problems); a refusal is said on the step (`rule: "site_check"`).
- **Two calls of the step** (`continue`, ADR 0006): the candidates at once
  (`Task.async_stream/3`), their answers as the checkpoint, then the judge. After a timer wait
  the step reads its checkpoint back from the step run of the same key that waited (a wait
  starts a new step run).

## Follow-up done: #277 (2026-12-21)

- **A slowed-down candidate's skill reads** are kept in the checkpoint with its `snoozed` entry
  (`so_far`: the messages they added, the reads, their usage; `AI.Skills.ask/3`), so the wake goes
  on from the turn that was slowed down and the candidate's tokens count every turn.
- **A judge's first verdict** that did not fit, when the second ask was slowed down, is kept in
  the checkpoint (`judge`: the answer, its object, the seconds): the step goes on once with that
  checkpoint, then waits, and the wake makes only the second ask.
- No query was added: the wake reads the checkpoint it read before.

## The check of #261 (fixed on master after f87ae23f)

- **The judge's message is fenced** (`Judge.messages/4`): the question and each answer sit
  between `<<<mark` and `mark>>>`, the mark random for each message and in none of the texts, so
  an answer cannot write a `# Answer D` the judge reads as another answer.
- **A slowed-down candidate waits** (`Compare.run/2`, `again/5`): the answers so far are the
  checkpoint (`continue`), the next call waits on a timer, and the wake asks only the snoozed
  candidates at their own places and usage turns, then judges. A second slow-down after the wait
  leaves that one out (`failed`). A judge's slow-down after any wait ends `unknown`.
- **The same model under another id** (`Judge.apart/2`): rows are also compared by llm_db's
  canonical model (the price lookup's path, `Spend.listing/1`), the provider's kind and wire read
  as calculations in the same models query; unknown ids compare as written.
- **The Library's shelves** put AI after Messages (`Library.Page` `designed/1`), as the Library
  board orders its groups; the Builder keeps AI second, as its Editor board does.

## Tests

- `test/mishka_automation/ai/compare_test.exs`: the `StepTypeCase` contract, settings, the judge
  kept apart (by row and by the same model id at another provider), no judge, the checkpoint, a
  failed candidate named, one answer winning alone, all refused, the sandbox, a dated snapshot of
  a candidate's model as the judge, one answer and a slow-down waiting, a second slow-down.
- `test/mishka_automation/ai/judge_test.exs`: the doctest, the shuffle, the verdict, the words,
  the fence a forged `# Answer D` cannot close.
- `test/scenarios/ai_compare_workflow_test.exs`: the engine runs three candidates and a judge on
  four stand-ins: the scripted letter wins and the output says why, four usage keys and model
  lines, the judge sees models only when asked, a refusing judge with no fallback ends
  `unknown`, a failed candidate named, a clash refused at publish and at run time (no call), a
  crash after the candidates asks none again, a judge's slow-down asks only the judge on wake,
  a candidate's slow-down waits and the wake asks only it (three candidate calls).
- `test/mishka_automation_web/library_page_test.exs`: seven shelves, "more categories" pressed
  until every shelf shows.

No real call was made: the "Done when" is proved on the stand-in.

## For the owner's host (:4030)

No resource changed: no `ash.codegen`, no migration. Pull and restart.

## Left for the next stages

- #266: the Builder's Setup of a compare step (a picker of the site's jobs and models for the
  candidates, the clash said as it is picked), "Run it for real", the run's Cost tab with a row
  per candidate and the judge (`step_run_id` and the turn on each usage row: 0 to 2 the
  candidates, 3 and 4 the judge).
- #262: skills text for the candidates (`AI.Prompt.system/2`'s `# TODO`).
- #43: the judge graders on `AI.Judge`.

## Gotchas

- A wait loses the step's checkpoint (new step run, `…:resume`): `FRICTION.md` 2026-12-21. A
  general engine fix would hand the checkpoint over on a wake; `ai.agent` (#260) may meet it.
- `Jido.Joi` reads scalars only, so the verdict's JSON schema is written by hand.
- Each candidate's place is its usage turn, so their keys never collide.
- Sentences carry bidi marks; tests compare with `unmarked/1`.
