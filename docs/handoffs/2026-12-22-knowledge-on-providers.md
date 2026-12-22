<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Knowledge on the site's model providers (#271, #294)

A Knowledge space and the site's reranker name a model provider by its slug
(`settings: %{"provider" => "openai"}`) and a model by its own id. How it works:
`docs/knowledge.md`, "Embedding".

## Where things are

- `ai/on_provider.ex`: `offers/2` (2 queries), `find/4` (3), `call/4` (one per key tried).
- `ai/provider.ex` and the kinds: `embeds/1`, `reranks/1`, `offers/3`.
- `knowledge/__page/picks.ex`: what both forms offer; the page reads it once and hands it over in
  the form's `defaults.offers`, so typing makes no query.
- `resources/__validations/knowledge_unused.ex`: a provider or a model in use is not removed.
- `Test.Knowledge.on_provider!/2`: a provider with its keys for a test.
- #294, what its calls cost: `ai/on_provider.ex` `call/4` on `AI.Call.checked/4` (the gate, the
  plugins, the usage row); `knowledge/embedding.ex` (asks before its transaction, waits when
  held); `knowledge/search.ex` (the question's vector before the arms, `said`);
  `knowledge/reader.ex` `who/1` (whom a call counts against). `knowledge/spend_test.exs` has it all.

## Numbers

- An embed: 3 reads to find the provider, its keys and the model's row, then 1 for the key. A batch
  finds them once. A question's embed took 1 read before.
- What #294 added, with one budget on the site: a batch of any size 8 (the gate's 4, its usage row's
  2, its hold let go and the budgets it brought near), and 1 for the pieces still there; a question
  asked for the first time 8. The next search with the same question adds none (7).
- Settings, Knowledge reads its offers with 4 queries when it opens or a provider changes, and 3 for
  each space it shows; a batch that ends reads only the numbers.

## Open

- #236: the hand checks against a real provider and a local model.
- A look in Chrome as a master and as a site admin; the page was checked from its saved HTML with
  the CMS's stylesheet, at desktop and phone width.

## Gotchas

- The gate locks budgets in a transaction of its own, so nothing that asks a provider may run inside
  one: the embed job asks in `before_transaction`, a search before `Retriever.planned/2`.
- A held batch queues itself again, so in a test `embed!(site, with_scheduled: true)` needs
  `with_recursion: false` while it is still held.
- `KnowledgeSpace.batch_held` is new: the host needs `mix ash.codegen` and `mix ash.migrate`.
- A row kept before #271 names a connection. It is not moved: Settings says what to pick, and its
  badge says "Not working: …" in amber, as for any model that cannot be called now.
- No page removes a provider yet; the action refuses.
- `config/test.exs` lets `api.cohere.ai` through the address check, so the reranker's test looks up
  no name; its calls go to a stub.
