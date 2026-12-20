# Handoff: Knowledge SDK close, #244 (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane closed Knowledge's SDK: one guide, the
published modules named, and an outside extension that proves the kit is enough on its own.

## What landed

- `docs/knowledge-plugins.md` (linked from `docs/INDEX.md`, `docs/knowledge.md` and ExDoc's
  extras): a table of every kind and moment, then a section per kind (linked and capturing source,
  parser, cut rule, enricher, embedder, search arm, reranker, memory system, eval cases) with a
  complete hook, its event, its telemetry and the case that proves it, and a Bumblebee embedder
  marked as an example.
- `mix.exs` ExDoc group "Knowledge SDK": `Knowledge`, the contracts, `Question`, `Reader`,
  `Tokens`, `Capture`, `Eval`, `Eval.Case`, `Chunker.Settings`, `System.Filter` and every
  `Test.Knowledge*`.
- `OutsideNotes` (`test/support/outside_notes/`, tests in `test/outside_notes/`): an article
  resource on ETS and one plugin of every kind but a store, each through a
  `use MishkaInstaller.Event.Hook` module, passing each kit case and a whole-path test.
  `test/mishka_automation/knowledge/sdk_boundary_test.exs` fails when it names a module outside
  the published groups (or one with no moduledoc), and when a guide snippet that shows it no
  longer matches its code line by line. The test boot sweeps `Elixir.OutsideNotes.` hooks.
- Rough edges the fixture showed, each fixed: a capturing source's own input keys were dropped
  (`Source` field `inputs:`, `Capture.input/2`); `KnowledgeEmbedderCase` with no `settings:` did
  not compile; `KnowledgeSourceCase` took `source:` (now `module:` like every case); the kit gained
  `space!/3` and `reranker!/3` for a developer's own embedder and reranker; `linked_memory!/3`
  forgets the site's taps on exit.
- `docs/testing-plugins.md` has the Knowledge kit table (what each case asserts and what it does
  not prove).

## Open

- A memory system has no outside fixture: `test/support/knowledge_reference_system.ex` is the
  runnable store and `KnowledgeSystemCase` proves it.
- `docs/knowledge.md` is current through #244; its scale section stays the plan until #245.
- `Parser.dropped_event/0` is the dropped event of every kind; it is named from `Parser` for now.

## Gotchas

- `mix format` with no `MIX_ENV=test` compiles the whole dev build in a fresh worktree (about 350
  MB); run it as `MIX_ENV=test mix format`.
- Testing rules: `FRICTION.md` rows of 2026-12-20, the skill's `references/testing.md`.
