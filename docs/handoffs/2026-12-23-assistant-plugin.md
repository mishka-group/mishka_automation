<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# An editor's assistant is a plugin a site picks (#322, stage 1 of the assistant)

## Where things are

All of it is in `mishka_cms_builder`, on its open PR 90 (branch `deps/mishka`). Read the moduledoc of
`MishkaCmsBuilder.Assistant` first: it is the contract #323 and #324 build on.

- An assistant is a descriptor of the kind `:ai_backend` on `builder:rails`: `key`, `label`,
  `editors`, `render` (the tab's body), `config.available?` (`{module, function}`, given the site and
  the editor, reads memory only).
- The site's pick is the setting `editor.assistant`, on Settings, Assistant.
- A change: `Assistant.ask(session.token, key, person)` in the page's own process when the message is
  sent, then `DocumentSession.apply_ops(token, ops, label, asked: ask, actor: person)`, and
  `Assistant.done(ask)` when the answer is whole. From a job, the actions of `AgentKindDocument` take
  the ask in the call's context (`Assistant.context/1`).
- The kind's `check/3` sees the assistant as `ctx.agent`, so the workflow kind's rules for an agent
  (no level, no limit raised) hold with nothing new here.

## What to know before #323

- An ask lives on the node of the page and ends when the page closes. A job on another node is
  refused, so the turn runs beside the page.
- An action of `AgentKindDocument` that is given an ask works in the session of the page that asked.
- The tests' two fake assistants are the builder's `test/support/assistants.ex`.

## Open

- An open tab keeps the assistant it was drawn with until the page loads again. A change it asks for
  after the site picked another is refused with a sentence.
- An answer that streams is the assistant's own body to draw (#324). The page editor's built-in chat
  shows an answer in one piece.
- A look in Chrome as a master and as a site admin, with a fake assistant installed (#322).
