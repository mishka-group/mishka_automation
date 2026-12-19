# Handoff: the Knowledge plan (2026-12-19)

Knowledge (memory and search) is researched and planned; nothing is built. Start at #229.

## Done

- `docs/knowledge.md`: the research and the design (pipeline and plugin kinds, search as the
  reader, permissions, freshness, evals, MCP and workflows, the SDK and its test kit, scale), with
  its sources.
- ADR 0037: the nine decisions and what was not chosen.
- The plan issue #228 (a sub-issue of #23) with 19 stages, #229 to #247, each with what it builds,
  its board, its events and telemetry, its tests and "Done when", and code for the SDK parts.
  Dependencies are set on GitHub.
- #23, #39 and #68: a dated comment that Knowledge now comes before the AI steps (owner), and
  their "blocked by #18" dependency taken off. #194 is the first step of #229.
- `GLOSSARY.md` (a Knowledge section, planned words), `TODO.md` (a Knowledge section, a line per
  stage), `docs/INDEX.md`, `docs/agents/jido.md` (`jido_memory` and `jido_eval` do not fit, with
  the reasons).

## Checks

- Docs only: no code, no test, no migration changed. `mix ci` was not run.
- The library facts were read from `deps/` at the versions in `mix.lock` (Ash AI 1.5.6, ReqLLM
  1.33, AshPostgres 2.16) and from pgvector 1.0.0's README and CHANGELOG.

## Guessed

Five rows of 2026-12-19 in `FRICTION.md`, all open, each closed by a named stage: partitions and
vectors of several sizes through `mix ash.codegen`, the `tsvector` column (#229), the sizes and
times under "Scale" (#245, #232), and the PDF reader (#237).

## Next

1. #229: the spikes and the host's `vector` extension. If partitions cannot be generated, amend
   ADR 0037 point 6 in the same commit and go on with whole tables.
2. #230 to #232 in order (data, index, search). Then the page stages (#233 to #235) and the
   embeddings stage (#236) can run side by side, as can #237 to #239, and #240 with #241.
3. Each stage: Opus builds, Sonnet writes and runs its tests, Haiku checks the page in Chrome as a
   master and a site admin; the handoff, `TODO.md`, `FRICTION.md`, `GLOSSARY.md` and the ADRs are
   updated in the stage's own commits.
4. In #239, file the linked-source issues in the blog's and the documentation's repositories.

## Questions for the owner

None that block. Decided without asking, and easy to change before its stage: the built-in
system's drawer gains a table of items that wait or failed (the design board gets it first, #239);
the suite's page (#69) is built for the Knowledge suite's Cases, Runs and Settings in #242, and
its Models tab stays with Stage 9; a local model is reached through Ollama or LM Studio, never
run inside the CMS node.
