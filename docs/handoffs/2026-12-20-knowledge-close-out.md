# Handoff: Knowledge close-out (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This work is on `master`, plus two commits on
mishka-group/mishka_cms_core#228 (`feat/agent-panel-parity`).

## What changed

- **Captured today follows a share request.** A whole-site capture's pill reads the note's newest
  request: "Asks: share with the site?", then "Shared with {place}" or "Kept for you alone", live
  (the capture table also follows `KnowledgeShareRequest`). `Capture.progress/1`,
  `KnowledgeCapturedToday.pill/1`, `Fragments.KnowledgeCaptureAdmin`.
- **A personal note's wording follows ADR 0037 point 11:** "Who can find it" and the notebook card
  say only its owner's own searches find it; no run does.
- **A pasted text's title** is its first line cut after a whole word (`Source.Text`).
- **The boards, measured:** the section titles are Space Grotesk; Add a source and a note's
  Archive are the boards' outlined 40 px buttons; core's record tabs are 41 px
  (`leading-[normal]`). 0 values above 1 px apart (`docs/knowledge-board-check.md`).
- **`config/test.exs` reads `POSTGRES_PORT`** so a `:scale` run can use a cluster of its own.
- **The guide:** `docs/artifacts/archive/knowledge-guide/` (18 pictures from :4030, both roles, a phone).

## Measured

- `vector_test`, `index_test`, `index_plugins_test`: 34 pass; the index job's span 4 to 7 ms.
- `search_bench_test` (`--include bench`): 8.3 ms by words, 12.6 ms hybrid on 10,000 pieces.
- A million pieces on a cluster with 1.5 GB `shared_buffers`: the admin's hybrid search p50 222 ms,
  p95 414 ms; HNSW 3.5 ms, the words ranking 98 to 111 ms. Memory is not the cause
  (`docs/knowledge.md`, "Measured", and its deploy note). #248 stays open.

## The full suite

`MIX_TEST_PARTITION=_close mix test --warnings-as-errors` at b11c6077: 4,911 of 4,916 passed in
588 s. The five failures were Knowledge's and are fixed, each test green again: the eval, share
request and source foreign keys had no index (054070ac); the eval forms' fields spanned two columns
of a one-column grid (33b0357b); the note life generator's action was a variable the generator test
cannot read (f5084234); the share and eval cases events had no words on the plugin page (51a03252);
and a hub test left an All sites tool off in core's settings cache for later tests (ce1c2ad3).
The host keeps its own migrations, so it needs `mix ash.codegen` and `mix ash.migrate` after
054070ac.

## Checked on :4030

Master (`localhost`) and site admin (`127.0.0.1`): every section loads real data; a real link
(hexdocs) captured in five steps, asked for the whole site, the master's "Asking to be shared"
moved live, Keep narrow with a reason landed in the note's Sharing history and the capture's pill;
a source's switch and Run it now; no error in the server log or the console.

## Open, and the owner's step

- **#236:** add a provider key in Settings, Connections (or run Ollama or LM Studio with an
  embedding model), then Settings, Knowledge: pick the model, See what it costs, Start; write the
  numbers here.
- **#240:** make a key in the admin hub, `claude mcp add` the site's hub address with it, search
  the site's notes from Claude Code and save one; see it wait for a person.
- **#245, #248:** the words arm's ranking on a 200,000-piece site (a top-N prefilter before
  `ts_rank_cd`, or a cheaper rank).
- **#247** waits for the AI step (#18); **#249** is the owner's future list.

## Gotchas

- Keep narrow needs its reason now (`required: true` on the ask); an empty one keeps the window open.
- `mix format --check-formatted` on `hub_client.ex` under test was not reproduced; delete
  `_build/test/lib/mishka_automation/.mix/cached_dot_formatter` first (FRICTION.md).
- `mix ci`'s `hex.audit` cannot resolve with Hex deps: core needs `vix ~> 0.45.0`, the lock has
  0.46.0.
