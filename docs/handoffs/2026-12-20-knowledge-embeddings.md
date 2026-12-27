# Handoff: Knowledge stage #236, embeddings (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "Embedding", rewritten as built; ADR 0037). Stages #229 to
#232 are in `2026-12-20-knowledge-stages-0-3.md`. This stage is on `master`.

## What is built

- **The embedder kind** `"knowledge:embedders"` (`MishkaAutomation.Knowledge.Embedder`, a
  guarded_struct contract) and the core `req_llm` embedder
  (`Knowledge.Embedder.ReqLlm`): models, sizes and prices from llm_db, the key from a site
  connection (`Sign.for_model/2`, opened for one call), sent only to the connection's address,
  local models as `ollama:` / `lmstudio:` / `vllm:` ids, no retry inside the call.
- **Two resources**: `KnowledgeSpace` (one model on one site: `building`, `live`, `retired`, its
  counts, tokens, cost, cursor, `held`, `failure`; `:embed` and `:purge` triggers on the new queue
  `knowledge_embed`) and `KnowledgeVector` (hash partitions by site, a `vector` with no size, a
  partial `halfvec` HNSW index per size 384 to 3072).
- **The embed job** (`Knowledge.Embedding`): a batch of one site, the next one queued after it
  commits, a snooze on "slow down", a failure kept on the space; the index job wakes the site's
  spaces; the swap is one update and the old vectors go two minutes later.
- **The `meaning` arm** (`Knowledge.Retriever.Meaning`) and hybrid search: RRF k = 60, each hit's
  `share` of words and meaning, the question's vector kept per space and text on the node
  (`Knowledge.Spaces`, which also keeps each site's spaces, forgotten across nodes by PubSub).
- **For the pages**: `Embedding.status/1`, `estimate/4`, `piece_states/2`. No page uses them yet.
- **The test kit**: `Test.KnowledgeEmbedderCase`, `Test.KnowledgeStubEmbedder` (word-list vectors,
  `script/1` for a snooze or a failure, installed for the whole suite in `test_helper.exs`),
  `Test.Knowledge.stub_embedder/3` and `embed!/1`.
- The #229 spike is gone; its pins live in `vector_test.exs` and `docs/agents/ash.md`.

## Numbers

- A page's search: 5 queries by words, 7 hybrid (`search_test.exs`); the index job adds one read
  of the site's spaces when the node does not keep them (`index_test.exs`).
- 10,000 pieces on this Mac (`search_bench_test.exs`, `--include bench`): words median about
  30 ms, hybrid (every piece embedded at 384) 43 to 48 ms alone, about 50 ms beside other test
  files, so the 50 ms bar is near its edge on this Mac. The meaning arm's vector query is
  about 14 ms; it was 25 ms before it named the site and ranked as the system (FRICTION).

### On a real provider (2026-12-26)

OpenCode Go, on a row of the Anthropic wire that embeds at its OpenAI address on the same host with
nothing set. Five short notes of a shop (returns, delivery times, opening hours, a recipe, a holiday
rule), five questions in other words ("can I send my shoes back?") and one that no note answers.

| | By words alone | `text-embedding-3-small` | `qwen3-embedding-8b` |
|---|---|---|---|
| The right note first | 0 of 5 | 5 of 5 | 4 of 5, the fifth is second |
| Found for the question nothing answers | none | none | all five notes |
| Size of a vector | | 1,536 | 3,072, asked of its own 4,096 |
| The five notes embedded | | 121 tokens, 3.0 s, $0.0000024 | 128 tokens, 1.3 s, $0.0000013 |
| A question | 0.01 to 0.03 s | 6 to 11 tokens, 0.8 to 1.1 s | 7 to 12 tokens, 0.8 to 1.2 s |

- The seconds are the whole search with one call over the internet, one run each. A question asked
  before is on the node and makes no call.
- The cost is the tokens at the price the provider's own list names; its answers name the same
  (`list_cost`).
- `test/mishka_automation/ai/embeddings_recorded_test.exs` replays both models with no key and
  records what is missing (`qwen3-embedding-8b` at 1,024 numbers there).

**A small space (2026-12-27).** With `qwen3-embedding-8b` every note passed the floor: its similarities
start high, and a space of fewer than 20 vectors has no centre to measure them against. The question of
such a space now loses the mean of eight everyday sentences before it is compared
(`Knowledge.Retriever.Meaning.apart/2`, `Knowledge.Spaces.plain/1`). The strengths on the recorded
answers, against the floor of 0.35:

| | `text-embedding-3-small` | `qwen3-embedding-8b` |
|---|---|---|
| English: the weakest right note, of five | 0.56 | 0.51 |
| English: the closest note to the question nothing answers | under 0 | 0.16 |
| German: the right note, and the closest to nothing | 0.93 and 0.33 | 0.66 and 0.16 |
| Arabic: the right note, and the closest to nothing | 0.72 and 0.24 | 0.77 and 0.01 |

- The sentences are English and serve the two other languages as they are. German on
  `text-embedding-3-small` has the least room: a floor set under 33% shows a note there.
- Tried on the same answers and dropped: the sentences' mean similarity as the background hid two of
  the five right notes; the notes' own mean, each note left out of its own, hides them where every
  note answers the question.
- The model's own limit: for "are you there at the weekend?" `qwen3-embedding-8b` puts the holiday
  rule above the opening hours. Both are shown.

## Open

- Nobody has tried a local model (Ollama or LM Studio) by hand. It speaks the same wire as the provider
  above: connect the server in Settings, Models and providers, pick its model in Settings, Knowledge,
  then read the space's `embedded`, `tokens` and `cost`.
- Settings has no board for the embedding part; the memory form's model needs per-memory
  spaces; the eval gate before a swap is #242; a large site's HNSW scan under a strict filter
  (iterative scans) is #245. All in TODO.md.
- `foreign_key_indexes_test.exs` (the pieces' composite keys, #231) and the Plugin page's event
  words (`automation:people:tiles`) fail on master before this stage; FRICTION has the row.

## Gotchas

- `docs/agents/ash.md`, "Knowledge's tables": name `site_id` in a vector query, or all eight
  partitions are probed; Postgrex has no `halfvec` type.
- ReqLLM's `embed/3` takes no `max_retries`: it goes in `req_http_options`.
- An AshOban trigger's scheduler job runs on `automation`, so a test that drains only
  `knowledge_embed` never runs the sweep: `embed!/1` wakes the spaces itself.
