# Handoff: Knowledge search by words on a large site (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane built #248, found by #245: the words
arm on the site of 200,000 pieces of the `:scale` test.

## What landed

- **Each text search config is a literal of the query** (`Retriever.Words`, one function clause
  per config of `Language.configs/0`). `to_tsquery($1::text::regconfig, $2)` is not a constant
  of the plan, so Postgres parsed the question once per match, in the rank and in the recheck.
- **The rank is a `CASE` of one `ts_rank_cd` per config**, not `ts_rank_cd` in the piece's own
  config (the same parse per row).
- **"Looked in" is a window of the ranking query**: six `count(*) FILTER (...) OVER ()` and the
  order `row_number() OVER (ORDER BY rank)`, so the rank is computed below the windows and no
  `tsvector` goes into them. Exact counts, no query of their own: five queries by words and seven
  hybrid on every site (the tests, `Search`'s moduledoc and `docs/knowledge.md` say so).
- **The reach filter is `reach = '{}'`** (`Search.base/2`), which the column's statistics answer;
  `cardinality(reach) = 0` was priced at 0.5% of the pieces.
- **Two partial GIN indexes** on the pieces, `search_config = 'simple'` and `<> 'simple'`, so the
  `simple` arm of a question reads a small index.
- The resource's `rank` calculation is gone (the arm was its only reader).

## Tried and left out (FRICTION.md)

- `ts_rank` over every match and `ts_rank_cd` over the best: the orders differ (25 to 41 of the
  best 50 kept from 200 candidates; all 50 only from 1,000, whose read back cost what was saved).
- One config per site: the partial `simple` index gives most of it with no recall question.
- `enable_nestloop = off` around the arm, and the plan without the memory index: no gain once
  the rank was a constant.

## Numbers

`docs/knowledge.md`, "Measured (#248)". The cold meaning arm (HNSW pages out of memory on the
laptop) is the rest of a slow hybrid search there.

## Open

- The meaning arm's cold reads on a laptop (FRICTION.md, open); nothing in the code.
