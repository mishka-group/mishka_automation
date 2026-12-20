# Handoff: Knowledge stage #243, rerankers and memory systems (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "The store", "Search" step 7; ADR 0037 and its #243
amendment). This stage is on `master`.

## What is built

- **Rerankers** (`"knowledge:rerankers"`, `Knowledge.Reranker`): off by default; `Reranker.pick/3`
  / `off/2` keep the plugin and model in the site's settings (`automation.knowledge.reranker`).
  Search hands the best 30 verified, readable hits to it, takes the limit after, and keeps the
  fused order on a failure (`:rerank` span: `reranker`, `count`, `outcome`). Built in:
  `Reranker.ReqLlm` (`ReqLLM.rerank/2`, Cohere models from llm_db, a connection's key).
  `search(…, rerank: false)` skips it.
- **Eval beside it**: a run on a site with a reranker names it (`EvalRun.reranker`) and keeps the
  numbers without it (`unranked`); the run drawer shows a "Without the reranker" column.
- **Memory systems** (`"automation:memory"`, `Knowledge.System`: `keep/2`, `search/2`, `read/2`,
  `forget/2`, by item ids): `System.Postgres` is the built-in one, with the hash-diff write and
  the arms moved out of `Index` and `Search`, same queries. A store is never trusted: pieces are
  re-checked by `System.Filter.match?/2` and their items read as the reader. A memory with notes
  keeps its system; a note moved or shared into another system is forgotten there and indexed
  again.
- **Page**: a store's chip opens its drawer (what it is, where notes are kept, memories using it);
  "Add a system through a plugin" shows the real hook, contract and test line, and names the
  installed stores; a stored note's "Its pieces" and "Who finds it" read the store.
- **Test kit**: `Test.KnowledgeRerankerCase`, `Test.KnowledgeStubReranker` (whole suite,
  `stub_reranker/2`), `Test.KnowledgeSystemCase`; `test/support/knowledge_reference_system.ex` is
  the ETS reference store that passes the case, as Postgres does.

## Tests

`knowledge/rerank_test.exs`, `knowledge/reranker/req_llm_test.exs` (Req.Test, no provider),
`knowledge/eval_rerank_test.exs`, `knowledge/system/{built_in_system,reference_system,
system_trust}_test.exs`, `mishka_automation_web/knowledge_store_page_test.exs` (master and site
admin), and the plugin points.

## Open

- Settings has no reranker picker (no board); a store's pieces are not embedded by Knowledge; see
  TODO.md (#243).
- `plugin_points_test.exs` still fails on the share events of #235 (FRICTION.md, TODO.md).
- Not checked in Chrome on :4030 in this lane.
