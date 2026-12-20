# 40. The words arm preranks every match cheaply, then ranks its candidates exactly

2026-12-20. #248 (second pass), #245.

## Why

After #248's first pass an Automation admin's hybrid search of the `:scale` test's large site
(200,000 pieces, a question of common words matching about 13,000) answered at p50 222 ms on a
cluster with memory to spare, against the 150 ms mark. The words arm's ranking query read 52,000
blocks in 64 to 90 ms on the owner's settings. `EXPLAIN (ANALYZE, BUFFERS)` showed three costs:

- `ts_rank_cd` over every match: 29 ms. `ts_rank` over the same matches takes 5.
- The reader's filter (`exists` of a readable memory) planned as a parameterized nested loop:
  Postgres prices each memory's matches by the average memory's (143 rows against 2,220), so it
  read the partition's GIN index once for each of the admin's six memories, and looked each of
  13,320 matches' items up alone (the `fresh` filter): 40,000 of the 52,000 blocks.
- At the chunker's target (300 tokens) a piece's row passes 2 KB, so Postgres moves its largest
  column, the `tsvector`, to TOAST, and the recheck, the rank and each coverage lookup read it
  there again: on 60,000 pieces of 300 words, 74 ms against 19 ms with it in the row.

## The decision

1. **Prerank, then rank** (`Retriever.Words`). The first query orders every match by
   `ts_rank × coverage²` and keeps four times the arm's limit as narrow rows with "Looked in".
   The second, which read those pieces anyway, orders them by `ts_rank_cd × coverage²` and
   answers the limit. A question matching fewer pieces than the candidates is ranked exactly as
   before. On the scale data (80 questions of one to five common words) and on 60,000 pieces of
   300 words whose words repeat (40 questions), the best 50 were the exact best 50 in the same
   order 79 times of 80; the 80th kept 42 of 50 and all of its best 10. The coverage must be in
   the prerank: `ts_rank` alone kept 25 to 41 of the best 50 (#248's first pass).
2. **No nested loops for the ranking query**: `enable_nestloop` is set off in search's
   transaction (`Retriever.planned/2`) for that query only and put back as it was. Postgres then
   reads the GIN index once and hashes the memories and the items: 12,000 blocks. The setting
   is local to the transaction and to the arm, so no other query of the host is planned
   differently, and the owner's Postgres config is untouched.
3. **A piece's `tsvector` stays in its row**: storage `MAIN` on `search` (a custom statement of
   `KnowledgePiece`, through `mix ash.codegen`), so the text moves to TOAST first.

## What it costs

Two `set_config` round trips around the ranking query (not counted among the search's five and
seven named queries); the second query sorts at most 200 rows by `ts_rank_cd`; a piece's row is
wider in the heap (237 MB against 140 MB for 60,000 pieces of 300 words, its TOAST table 70 MB
against 180 MB). Measured on the owner's laptop (load 4 to 7): the admin's words search p50 / p95
117 to 174 / 187 to 380 ms before, 73 / 105 ms now; hybrid 113 to 204 / 172 to 301 ms before,
132 to 139 / 198 ms now (`docs/knowledge.md`, "Measured"). The live eval suite on the owner's
Gemini space is unchanged (its questions match fewer than 200 pieces).

## Left out

- **Coverage alone as the prerank**: 13 of 40 questions kept their order.
- **The arms in parallel**: a `Task` leaves search's transaction and its settings.
- **A planner setting for the host** (`random_page_cost`, `shared_buffers`): the owner's config
  is the owner's; the deploy note in `docs/knowledge.md` stays a note.
