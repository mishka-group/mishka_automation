<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Knowledge on the site's model providers (#271)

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

## Numbers

- An embed: 3 reads to find the provider, its keys and the model's row, then 1 for the key. A batch
  finds them once. A question's embed took 1 read before.
- Settings, Knowledge reads its offers with 4 queries when it opens or a provider changes, and 3 for
  each space it shows; a batch that ends reads only the numbers.

## Open

- #294: an embed and a rerank keep no usage row and pass no budget gate, hold or monthly cap.
- #236: the hand checks against a real provider and a local model.
- A look in Chrome as a master and as a site admin; the page was checked from its saved HTML with
  the CMS's stylesheet, at desktop and phone width.

## Gotchas

- A row kept before #271 names a connection. It is not moved: Settings says what to pick.
- No page removes a provider yet; the action refuses.
- `config/test.exs` lets `api.cohere.ai` through the address check, so the reranker's test looks up
  no name; its calls go to a stub.
