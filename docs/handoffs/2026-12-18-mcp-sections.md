# Handoff: an MCP holds whole extensions, and says how it sends its tools (2026-12-18)

Lane B of the F1/F2 plan, part of #188. Built on `fix/hub-key-window` (PR #212) at fc362edd, on
a local branch; the commits are cherry-picked onto the PR. ADR 0035.

## Done

- **The bar is gone.** A hub card and a "Made here" row say "Search" or "Full list", what an
  agent on the MCP gets now (`Sections.mode_text/1`, `McpPage.reach/2`).
- **How tools are sent.** `HubMcp.list_mode` (`:auto`, `:search`, `:full`) in the New MCP and
  Edit windows. The site's tool list budget is the setting `automation.hub.full_budget` on
  Settings, Limits (`Hooks.HubLimits`, 0 is no limit); unset, the host's `:hub_full_budget`.
  `Protocol.Full.as_listed/3` reads MCP, then site, then host, from memory.
- **Whole sections.** `HubMcp` `apps`, `tool_groups`, `excludes`, `master_tools`;
  `Group.holds?/2` for `holds: :sections`; `Catalog.made_names/2` for every count. Checks in
  `Validations.HubMcpTools` (one of tools, apps or groups; known apps on the site; known group
  tags; valid leave-outs; only a master sets `master_tools`) and `Validations.HubMcpOpen` (an open
  MCP is picked by name only).
- **The windows.** `Templates.SectionsPick` (chips with counts, searchable and paged past 20)
  for Whole extensions and Whole groups; Leave out (`ToolsPick` on `excludes`) once a section is
  picked; "Include master-only tools" for a master only (`AdminSite.master?/1`); a tool a picked
  section holds is greyed in the tool list.
- **Lua.** The kept `cms.*` surface keys on `Catalog.version/0`, so a tool an extension adds is
  in the tree at once.
- **Kit.** `Test.HubLua.mcp!/2`, `Test.HubToolCase.sections_mcp!/2`; `docs/hub-plugins.md`.

## The host

One codegen for the five new columns of `mishka_automation_hub_mcps` (`list_mode`, `apps`,
`tool_groups`, `excludes`, `master_tools`), for example `mix ash.codegen hub_mcp_sections`, then
`mix ash.migrate`. Checked on a clone of the dev database: five `add`s with defaults, nothing else.

## Open

- A whole outside server as a section, and a per-key choice of how tools are sent: TODO.md,
  MCP hub (issues to file).
- The live check in the browser pane was not done: signing in there was blocked, so the windows
  are proven by `hub_mcp_sections_form_test` and `hub_mcp_sections_page_test` only.

## Gotchas

- On the hub a master with one site picked is handed to the page as that site's admin: a gervaz
  `visible` fn sees `current_user.site_id` set and `master_user?: false`. Ask
  `MishkaCmsCore.Accounts.AdminSite.master?/1` (FRICTION).
- `Dev.Generator.hub_mcp/1` fills every accepted attribute it is not given with a random value;
  it now sets `list_mode: :auto` and empty sections.
- On this worktree `deps.get` moved `phoenix_live_view` to 1.2.18, which breaks the core's
  tokenizer; a local, uncommitted `{:phoenix_live_view, "1.2.16", override: true}` held it
  (core#223).
