# Handoff: the words arm's ranking on a large site, second pass (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane finished #248 (the first pass is
`2026-12-20-knowledge-words-speed.md`), with #245's `:scale` data, on the owner's laptop
settings (Postgres.app 18.7, 128 MB `shared_buffers`, untouched).

## What landed

- **Prerank, then rank** (`Retriever.Words`, ADR 0040): the ranking query orders every match
  by `ts_rank × coverage²` and keeps four times the arm's limit; the read of those pieces orders
  them by `ts_rank_cd × coverage²`. Same best 50, same order, 79 of 80 measured questions.
- **`enable_nestloop` off for the ranking query only**, put back as it was (`hashed/1`), in
  search's transaction: one GIN read, the memories and items hashed (52,000 to 12,000 blocks).
- **`search` has storage `MAIN`** (`KnowledgePiece` custom statement `search_inline`), so a
  300-word piece's `tsvector` is not read from TOAST. A host takes it with
  `mix ash.codegen knowledge_search_inline` and `mix ash.migrate`; rows written before keep their
  place until the index job writes them again.
- Tests in `plans_test.exs`: the two-stage order equals the exact order past the candidates,
  the setting is put back (`on` and `off`), every partition's storage is `MAIN`. The pinned
  counts (five by words, seven hybrid) hold: the two `set_config` calls carry no source.

## Numbers

`docs/knowledge.md`, "Measured": the admin's words search p50 / p95 73 / 105 ms (117 to 174 /
187 to 380 before), hybrid 132 to 139 / 198 ms (113 to 204 / 172 to 301); a project member's
hybrid 53 to 61 / 75 to 81 ms. Live eval suite on the owner's Gemini space at :4030: see #248.

## Tried and left out (FRICTION.md)

`NOT IN` a hashed subplan for stale items, `NOT EXISTS` with a partial index, a lower
`random_page_cost`, the arms in parallel Tasks, coverage alone as the prerank.

## Open

- The meaning arm read cold on the laptop (FRICTION.md): up to 68 ms of a hybrid search at p50
  when its HNSW pages left the 128 MB of `shared_buffers`; the deploy note in `docs/knowledge.md`.
