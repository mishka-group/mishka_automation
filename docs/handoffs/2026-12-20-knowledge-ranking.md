# Handoff: Knowledge search ranks by strength (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane fixed the ranking the owner found on
the live Gemini space (#236, comment 7886566991; site local-store, `google:gemini-embedding-001`,
171 pieces). The decision is ADR 0039.

## What was wrong (measured with the live question vectors)

- The words arm joins a question's words by OR. "get" and "help" are in the title of the long
  "Use Ash and get an MCP for free" article, so every piece of it matched, and the words arm
  placed it first. Stop words were already dropped (`english` config): "how long do I have to
  get my money back" is `long | get | money | back`.
- Plain RRF counted that first place as much as meaning's; meaning alone ranked all five
  questions right (the right notes at 0.70 to 0.74 cosine, the space's mean 0.55).
- The page's score was the fused rank against the best rank (`score * 61`), so 1.00 or 0.9x for
  every hit; the share was each arm's part of the fused rank, near 50/50 at `k = 60`.
- The Pieces tile counts the pieces the person can read (168 master, 94 site admin), Settings the
  whole space (171): it is now labelled "Pieces you can read".

## What landed

- `Retriever.Words`: coverage (the part of the question's words a piece holds), one lookup a
  word, ranks `ts_rank_cd × coverage²`, carried as `:strength`.
- `Retriever.Meaning`: strength against the question's background (cosine to the space's centre,
  `Spaces.centre/1`), a floor (Settings, Limits: "Closest a meaning hit must be", 35%).
- `Search.fuse/2`: weighted RRF, meaning 1, words 0.5 ("Weight of exact words beside meaning"),
  three times for `Question.exact?` (a quote, a code, a number); `score` is a relevance, `share`
  each kind's part (100/0 for a meaning-only hit).
- The dev eval suite gains the owner's five questions (`Dev.EvalSamples`), added to the live
  suite too.
- `knowledge.save`'s `describe_tool` example is a whole note (`Hub.Tool` `example`).

## Numbers

Eval suite on the live Gemini space, 30 cases, as the master (personal notes left out):

| Run | recall@3 | MRR | words alone recall@3 / MRR |
|---|---|---|---|
| Before (01a2937f) | 0.983 | 0.900 | 0.883 / 0.787 |
| After (01a293a3) | 0.983 | 0.983 | 0.867 / 0.837 |

"Talk to a person" and "Parcel day" went from place 2 to 1; recall@3 stays 0.983 because "Parcel
day" also expects the master's personal Monday note, which an eval never reads. In the page, as
the master, "how long do I have to get my money back" now answers Refund policy 0.96 (100/0),
Refund window k241 0.91, refund-rules 0.88, and the Ash article not at all.

Speed: the small `:scale` run (40 sites, 60,000 pieces, large site 30,000) holds the plans and the
5 / 7 queries; the large site's ranking query 9.4 to 9.7 ms against 9.3 to 10.2 ms before. The
10,000-piece bench is inside the laptop's noise.

## Open

Nothing new; the local-model check of #236 stays open.
