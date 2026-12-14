# Handoff: readable agent cards and the live activity line (#204) (2026-12-14)

Automation commit on local master (cherry-picked from the worktree `_wt_cards`, branch `cards`);
the builder's half on `mishka_cms_builder` `feat/editor-agents`. Not pushed. ADR 0031 holds the
choices (amendment "a card a person reads, and who is working now").

## Done

- `Hub.ClientApp`: the MCP `clientInfo` an agent sends is kept on `HubClient.app` (new column),
  written only when it changed.
- `Hub.Asked`: what a card is about (title, editor address via `runtime:document:editor_url`),
  its sentence in the site's language (the card's title) and in the editor ("this draft"), and
  who asks ("Claude Code · key …").
- `Hooks.BuilderAgentCards` gives the builder `said`, `who` and the card's page on Decisions;
  the Decisions page links the document's editor (`Parts.editor_link/1`, local paths only).
- `Hooks.BuilderAgentAbout` answers `builder:agent:about`: the MCP, the key's hub page, calls today.
- `Changes.HubLeaveEditors`: a revoked key leaves every editor at once.

## Tests

`test/mishka_automation/hub/readable_cards_test.exs`, the "an agent's card about a document"
describe of `decisions_page_test.exs`; the builder's `agent_connect_test`, `agent_activity_test`,
`kind_agents_test`.

## Open

- The host needs `mix ash.codegen hub_client_app` and a migrate for `mishka_automation_hub_clients.app`.
- Chrome check on :4030 as a master and a site admin (owner rule).
- `hub_real_test`'s two Clients card tests expect four rows since c2e66fbb made it eight (FRICTION).
- A Recent row opens the History sheet, not its entry (TODO.md).
