# Handoff: the agents banner and the hub's "Open to agents" (2026-12-14)

Commits on local master (cherry-picked from the lane `agentdocs`, not pushed), and on the sibling
`mishka_cms_builder` branch `feat/editor-agents` (not pushed). ADR 0031's amendment holds the
choices.

## Done

- **Builder: one slim agents banner** at the top of every editor's Assistant tab (page, layout,
  error page, component, the workflow builder): the bot icon, "Agents", a status line (Off, On,
  On with N agents here now) and the switch always in reach. Pressing the row opens the details
  (what it means, who turned it on and when, Connect an agent with its chips and copy) below
  it, `Phoenix.LiveView.JS` only; the chat keeps its room.
- **Builder: "Open to agents" on the MCP hub**, added on `"dashboard:page_parts"`
  (`MishkaCmsBuilder.Plugins.HubOpenToAgents`, a wide panel at order 45): a gervaz table of
  `AgentAccess` (kind, name, site for a master on All sites, who and when), a search by name, a
  Kind filter, Turn off, Open in its editor, and "Open to agents…" with a searchable, paged
  picker. Every change runs `AgentAccess`'s own actions as the person.
- **Builder event `"builder:agent:documents"`**: a kind's package names its records for the
  list and the picker. The switch refuses a kind's record the person may not open
  (`Validations.KindRecordReachable`).
- **Automation: `Hooks.BuilderAgentDocuments`** answers it for `automation.workflow`, scoped as
  `Pickers.workflows/2`, one read.

## Tests

- builder `open_to_agents_test.exs` (14), `builder_live/agents_test.exs` and
  `kind_agents_test.exs` (banner), plus the agent document and policy suites.
- Automation `hub_open_to_agents_test.exs` (5: master on All sites and with a site picked, site
  admin, no section without an editor, picker and refusals, realtime both ways with the workflow
  builder), `builder/assistant_connect_test.exs` (updated ids).

## Checked on :4030

Site admin on `localhost` and the e2e master (All sites and one site picked), at 1440 and 375: the
banner closed and open in the page and workflow builders, the picker of workflows and components,
a save, Turn off, and both ways live (the hub's Turn off turns the open builder's switch off; the
builder's switch adds the hub's row). Server log clean. The Browser pane answers `confirm()` with
Cancel, so Turn off was pressed with `confirm` stubbed in the page.

## Gotchas

- Gervaz reloads a `depends_on` child only for a relation parent; the Document picker is a
  `:select` in `mode :search` that reads the Kind from the form's params instead.
- A switch on a gone workflow keeps the noun (Workflow) with "Gone or archived"; a master's
  switch reads Master to a site admin, as the editor's banner does.

## Open

- A master with one site picked acts as that site (FRICTION's acting-master row), so their
  picker has no shared components; All sites has them.
- The host `mishka_cms` needs no migration for this (no new column).
