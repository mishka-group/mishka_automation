# Handoff: Knowledge at scale (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane built #245: a million pieces over
500 sites measured, what the measures showed fixed, and the shapes held by tests.

## What landed

- **The meaning arm's two paths** (`Retriever.Meaning.path/3`): an exact sort through the
  reader's filter up to 20,000 vectors (or a run's search narrower than its project); past that
  the HNSW index of (site, space, size) alone, its candidates read through the filter, three
  rounds at most. Before, the planner drove from the pieces and never reached HNSW (1.3 s).
- **One transaction for a search's arms** (`Retriever.planned/2`): `plan_cache_mode =
  force_custom_plan`, `hnsw.ef_search` from the site, `hnsw.iterative_scan = relaxed_order`. The
  generic plan of a prepared statement pruned no partition and read no index.
- **"Looked in" without a window**: counted from the ranked rows below the limit, one aggregate
  per scope past it (one query more: six by words, eight hybrid).
- **Site limits** (Settings, Limits): `knowledge_candidates` (50), `knowledge_ef_search` (100),
  `knowledge_search_days` (365).
- **The search log purge**: `KnowledgeSearch :purge`, nightly, 1,000 rows a slice
  (`PurgeSearches`); `purge_test.exs` holds it with the retired space's vectors and archived notes.
- **An index on memories** (`site_id`, `kind`).
- **Tests**: `plans_test.exs` (default run: one partition, the path, the counts),
  `embed_fairness_test.exs`, `purge_test.exs`, `scale_test.exs` (`:scale`, with
  `MishkaAutomation.Test.KnowledgeScale`); the #231 and #232 speed bars are held with a margin
  (`index_test.exs`, `search_bench_test.exs`).

## Numbers

`docs/knowledge.md`, "Scale" and "Measured". The large site (200,000 pieces) misses 150 ms: its
words arm answers in 250 to 500 ms; #248 holds the plan. Middle and small sites answer in 3 to 35 ms.

## Open

- #248: the words arm on the large site (rank, capped counts, one config per site).
- The `:scale` test was run at full size through the scratch scripts and at 40,000 pieces as
  committed; a full committed run needs about 20 minutes and 5 GB free.
- CI runs no job (account billing), so the bars were read locally only (FRICTION.md).
