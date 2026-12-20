# Handoff: Knowledge stage #241, Knowledge in workflows (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "As built (#241)"; ADR 0037). This stage is on `master`.

## What is built

- **Two step types** in a new `knowledge` family (shelf "Knowledge"): Search Knowledge
  (`StepType.KnowledgeSearch`, `knowledge.search`, read only, runs in memory too, outcomes
  `found` / `nothing`) and Keep a note (`StepType.KnowledgeSave`, `knowledge.save`, undoable,
  `repeat: :ours`, so the engine keeps the note once by key through `deliver/2`; durable runs
  only). Hooks: `Hooks.KnowledgeStepTypes`, `Hooks.KnowledgeStepFamilies`.
- **What a workflow and a step read and write**: `definition["knowledge"]` (`reads`, `writes`),
  set on the workflow rail (`Builder.WorkflowKnowledge`); a step's own `memory_ids` / `memory_id`
  (`Builder.KnowledgeSetup`). `Knowledge.StepMemories` joins them. Nothing named = every memory
  the run's person may read, kept to the workflow's project (`RunReaders.in_project/1`).
- **One reader per run** (#232's leftover): `Knowledge.RunReaders` keeps the reader in ETS per
  run, person, permissions and job process, and drops it when that process ends. The Lua
  `knowledge.*` calls use it too.
- **Pages**: the step rail shows "Knowledge it reads / writes"; One workflow's Knowledge chips; a
  run's "What it read" opens the one note's "Used by runs" tab; the Control room's "Read by runs
  today". Their samples are gone.

## Tests

`step_types/knowledge_steps_test.exs`, `knowledge/workflow_steps_test.exs` (a real workflow:
save then search as a site user, project and personal limits, cross site, crash after a step
keeps one note, telemetry by message), `knowledge/step_memories_test.exs`,
`mishka_automation_web/knowledge_in_workflows_test.exs`.

## Checked on :4030 (master)

A new workflow with Keep a note and Search Knowledge: sandbox try, publish, a real run (level 1,
two cards approved). The note was kept (`needs_approval`, the General memory holds workflow notes);
the search read two site notes, and each note's "Used by runs" lists both runs. No error in the
server log.

## Open

- A held note is found by no search, while its page says its workflow can read it (FRICTION,
  TODO.md).
- "What it read" with more than one note opens the whole Knowledge page (TODO.md, #228).
- Keep a note does not run in a memory run (FRICTION).
