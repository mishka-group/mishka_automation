# Handoff: the Knowledge board check (2026-12-20)

The plan is #228. The owner asked that every part built from the HTML boards work in real scenarios, with real tests, and never be left half done.

The inventory is in `docs/knowledge-board-check.md`. It has 60 elements:

- before: 45 worked, 5 looked right but showed a fixed sentence, and 10 were missing;
- after: 58 work, and 2 wait on a later stage, each saying so on the page.

Everything is on `master`.

## What is built

- **A note's pieces** (#234, #236). "Its pieces" is a gervaz table (`Fragments.KnowledgePieceAdmin`, template `KnowledgeNotePieces`). Each piece shows done, embedding or full text; its `embedded` calculation is `exists(vectors, space.state == :live)`. The table is live as a batch is embedded (`Topics.knowledge_pieces/1`). The foot names the live model and links to Settings. The Pieces stat counts what waits.
- **The built-in drawer** (#233).
  - It shows the note and piece chips, the model, the embedded share, what waits, the usual search time, and the size of the text and vectors (`Numbers.size/3`).
  - It has Close and Open its settings.
  - The Evals button follows each run (`Topics.eval_runs/1`).
- **Settings, Knowledge** (#236, #243). This is `Settings.Knowledge`, order 58.
  - Model for embeddings: `Knowledge.Page.EmbeddingForm` (`:estimate`) answers what a start would embed and cost. Start asks first, then calls `KnowledgeSpace :start` (`:master_start` for a master of no site). It shows the live share, tokens and cost, the building space and why it is held. Turn off and Stop building ask first.
  - Reranker: `Knowledge.Page.RerankerForm` (`:pick`) calls `Reranker.pick/3`. Turn off calls `off/2`.
  - Only a person with Automation's settings may price, start or pick.
- **The memory form** names the site's model for embeddings, read only.
- **The source form** says a chat room comes with a chat channel plugin (#46).
- **Real-scenario tests** in `test/scenarios/knowledge_*.exs`: a site admin's day, a workflow, evals, hub and feed. There is also the dev seed workflow "Knowledge check".
- **Fixes:**
  - a source into a shared memory asks to share with that memory;
  - the memory name check no longer compares an owner to nil;
  - the drawer printed "usual time" twice;
  - each model's choice carries its provider's id.

## Tests

- `knowledge_note_page_test.exs`
- `knowledge_built_in_drawer_test.exs`
- `settings_knowledge_test.exs`
- `knowledge_page_test.exs`
- `knowledge_sources_page_test.exs`
- `eval_suite_page_test.exs`
- `hub/automation_tools_test.exs`
- `test/scenarios/knowledge_*`

## Checked in the browser on :4030

As master on localhost and as a site admin on 127.0.0.1:

- the drawer, and Open its settings;
- the note's pieces table and its foot;
- Settings, Knowledge: model search, See what it costs, Start's question then Cancel, reranker pick then Turn off, and the required-field error.

Start was not confirmed on the shared dev site: it has no provider key, so the space would fail every batch. The tests prove Start with the stub embedder.

## Open

- #236: a model per memory ("A smaller one"). It needs a space per memory.
- #46: a chat room source.
- #247 and #18: AI summaries and tags.
- The hand checks of embeddings against a real provider and Ollama (TODO.md, #236).
- FRICTION.md lists the open rows: a source into a shared memory, and "Knowledge check" proved only as master.
