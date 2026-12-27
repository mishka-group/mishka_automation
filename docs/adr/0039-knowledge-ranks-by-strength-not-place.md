# 39. Knowledge ranks by how strong a piece is, not only by its place

2026-12-20. #236 (the owner's first Gemini run, comment 7886566991), #242.

## Why

On the owner's live Gemini space (171 pieces), "how long do I have to get my money back" and
"when can I talk to a human for help" put a long Ash article first, above the refund and support
notes. The words arm joins a question's words by OR (so a person's phrasing still matches), and
"get" and "help" are in that article's title, so the words arm placed its pieces first; plain
reciprocal rank fusion counts a first place in either arm the same, whatever the arm thought of
it. The page then showed the hit's fused rank against the best possible (1.00 or 0.9x for every
hit) and each arm's part of the fused rank (near 50/50 for most hits, because an arm's place 1
and place 9 differ by little at `k = 60`).

The meaning arm alone ranked all five questions right: the right notes at 0.70 to 0.74 cosine,
the rest of the space at 0.49 to 0.66, its mean 0.55.

## The decision

1. **Each arm says how strong a piece is** (`:strength`, 0 to 1). Words: coverage, the part of
   the question's words (stemmed, stop words out) the piece holds, one lookup a word in the same
   query; the arm ranks by `ts_rank_cd × coverage²`. Meaning: `(similarity - background) /
   (1 - background) × 2.5`, at most 1, where the background is the question's cosine to the
   space's centre (the mean of its similarities to every piece). That takes each model's own
   scale out without a table of models: Gemini's unrelated 0.55 and another model's 0.15 are
   both 0.
2. **A meaning piece under a floor is not a hit**: the site's "Closest a meaning hit must be",
   35% unless set. Every piece has a nearest neighbour; without a floor the arm's 50 nearest
   filled a search with noise.
3. **Weighted RRF, `k = 60`**: `weight × strength / (60 + place)`. Meaning weighs 1, words 0.5
   (the site's "How much exact words count"), three times as much for a question that
   names something exactly (a quote, a code, a number), where an embedder blurs an id into its
   neighbours. The weights are left aside when only one kind of arm answers.
4. **The hit's score is a relevance, its share says who found it.** Score: each arm's strength
   times its weight against the largest, joined as `1 - (1 - a)(1 - b)`. Share: each kind's part
   of the fused sum, so a hit only meaning found is 100/0. The step, the hub, Lua and the page all
   read the same two numbers.

## What it costs

One query a space and an hour on a node (the centre, of up to 2,000 vectors; none for a space of
fewer than 20 vectors), one dot product a question, one lookup a question word over each match
in the words arm's ranking (computed once there, read again for the 50 answered pieces). The
10,000-piece bench and the small `:scale` run stayed inside the laptop's noise: the large site's
ranking query 9.4 to 9.7 ms against 9.3 to 10.2 ms before. `ts_delete` over the question's words,
tried first, copied each match's `tsvector` and cost a quarter of that query.

**2026-12-27:** a space of fewer than 20 vectors is measured too. Its question loses the mean of eight
everyday sentences' vectors before it is compared (`Knowledge.Spaces.plain/1`), one more call to the
embedder a space on a node, so a model whose similarities start high no longer finds every note of a
small site for any question.

## Left out

- **Inverse document frequency** in the words arm (a word in 40 pieces weighs less than one in
  2): a window per question word over every match, then the rank above it, is two levels of the
  query the #248 work just flattened. Coverage and the weights carry the cases measured.
- **Per-model calibration tables**: a number per model would be a guess for every model not
  measured; the background measures each space itself.
- **Ordering by the score**: RRF keeps the order, so an arm that ranks well but says nothing of
  its strength (a plugin's store) still fuses; the score may differ from the order by a little.
