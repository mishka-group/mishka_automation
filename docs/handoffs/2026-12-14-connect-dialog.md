# Handoff: the editors' "Connect an agent" dialog (#204) (2026-12-14)

Automation work on the branch `wizard` (worktree `_wt_wizard`, from master `bcb29a3d`), cherry-picked
onto local master; not pushed. The builder's half is on `mishka_cms_builder` `feat/editor-agents`
(commit "every editor connects an agent in a guided dialog…"). ADR 0031's amendment "The builder
connects an agent in a dialog" holds the choices.

## Done

- **Builder** (`MishkaCmsBuilder.AgentConnect`, `MishkaCmsBuilderWeb.Live.AgentConnect`,
  `PageAgents`): the four-step dialog in every editor, opened from the banner's "Connect an agent"
  accordion or by itself on the first switch; the banner details and that accordion animate with
  `data-open`/`inert` (200 ms, none for reduced motion); the document's cards above the banner with
  Approve and Reject (reason chips, the note required); "Connected" from a broadcast or the
  person's agent in Presence. With no plugin it says no MCP hub is installed.
- **Automation:** `Hooks.BuilderAgentConnect.guide/3` (the guide), `BuilderAgentKey`,
  `BuilderAgentCards`, `BuilderAgentAnswer`, `BuilderAgentStatus`; `Wait :document_cards` (bypass
  `actor_present()` plus `MayAnswer`, like the deck); `Hub.Call` writes `about` and `agent` in a hub
  card's decision; `HubClient.keys/0`.
- **Tests:** `test/mishka_automation/hub/builder_agent_dialog_test.exs`; in the builder
  `builder_live/agent_connect_test.exs` and the kind dialog in `kind_agents_test.exs`, with the
  stub package `test/support/plugins/agent_guide_plugins.ex`.

## Open

- Nothing for this task. Checked at :4030 as a master and a site admin, desktop and phone width,
  with a real call turning "Connected" live and the owner's Approve on a real card. Both test keys
  are revoked.

## Gotchas

- A worktree has no generated migrations: run `MIX_ENV=test mix ash.codegen setup` in it
  (FRICTION.md, 2026-12-14). The main checkout's ignored `priv` holds two migrations named `setup`.
- `mix format` without `MIX_ENV=test` builds `_build/dev` in a worktree whose `_build/test` is
  linked: use `MIX_ENV=test mix format`.
- A refusal needs a note (`AnswerShape`); the dialog's Reject stays disabled until words are typed.
