# Handoff: which database a Knowledge step reads, in the builder (2026-12-20)

The owner asked where a Search Knowledge step picks its database, so one workflow can read
database A in one step and database B in another. On `master`.

## How it works

A step picks memories, not databases; each memory names the system that keeps its notes
(`KnowledgeMemory.system`: `built_in` = Postgres with pgvector and full text, a plugin store on
`"automation:memory"` such as Qdrant, or a linked source). `Knowledge.StepMemories` narrows the
workflow's reads per step, and `Knowledge.search/3` reads each store and merges the hits after
the reader's filter. Nothing new in the engine.

## What changed

- Every memory picker (step "Memories it reads", "Keep it in", Workflow tab "Knowledge it reads"
  and "Knowledge it writes") and the step's Knowledge lines show "Name · Built in (Postgres with
  pgvector)" or the plugin store (`Builder.KnowledgeSetup.readable/1`, `labelled/1`,
  `Knowledge.Systems.short/1`, `named/2`; still one query).
- The built-in system's store reads "Postgres with pgvector" (memory form, drawer).
- A Knowledge step's Setup: the Knowledge card ends with the several-databases line, the memory
  picker comes right after it, "+ Value from a step" after the form. "Keep it in" takes the whole
  row.
- The inspector header says "Reads from ..." / "Keeps its note in ..." when a step's database is
  not the built-in one alone (`StepRail.databases/3`). The canvas card is unchanged: a card draw
  holds no memory rows, and reading them per draw would add queries.

## Tests

`test/mishka_automation_web/builder/step_databases_test.exs` (reference store plugged in: two
steps on two systems, each run step reads only its memory, "What it read" opens both; master and
site admin), `step_types/knowledge_steps_test.exs`, `knowledge_in_workflows_test.exs`.

## Checked on :4030

Master: Search Knowledge on the owner's "ks3 flow" shows the header "Reads from Built in
(Postgres with pgvector), Site pages, Mishka Blog, Mishka Document", the picker under the card,
and each option with its system; Keep a note shows "Site memory · Built in (Postgres with
pgvector)", and the Workflow tab's pickers name each system. Site admin (`qa-site-admin`, signed
in on 127.0.0.1:4030, the master's session kept on localhost) sees the same header, card and
picker. No error from our code in the server log.

## Open

- The Knowledge developer guide (`docs/artifacts/knowledge-developer-guide/`, figs 26, 29, 32)
  still shows the old Setup; edit its index.html directly, not the generator.
