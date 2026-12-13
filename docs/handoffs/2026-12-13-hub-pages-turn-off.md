# Handoff: built-in MCPs turn off, and the hub pages draw only real data (#198, #199) (2026-12-13)

Branch `hub-pages` in the worktree `_wt_hubpages`, on master `7865eab7`. Not pushed. Plan #197
stages 6 and 7; ADR 0028.

## Done

- **#198, Turn off a built-in MCP.** `automation.hub.group_off.<key>` in settings
  (`Hub.Settings.group_off?/2`, a site's value over All sites' both ways), `Catalog.asked/2`
  leaves an off built-in out (its address answers 404), `ToolChange :hub_group`
  (`switch_hub_group/4`) writes it with an activity line and refuses another site, an unknown key
  and the default key group. Turn off (asks, names the keys that wait on one site) and Turn on on
  the card and in the MCP page's head, for `hub:manage`; an off card stays muted with "Off" and
  "Built in: it can be turned off, not deleted." Both pages follow the settings broadcast.
- **#199, no invented data.**
  - The cards on All sites say "Pick a site to see its people and calls"; the address card and
    the MCP page's head say "Pick a site to see its address" when the site's address is not known.
  - A card's tokens read "about N tokens of a 32,000-token window, estimated".
  - An MCP's Tools tab counts each tool's calls today and its People tab each person's
    (`Hub.Numbers.calls_today/5`, one aggregate per page or per MCP; "—" on All sites).
  - A client's fifth tile, "Tools it sees" (`Facts.tools_seen/1`, as the door hands them; "none"
    when it cannot connect).
  - The server page's and the hub page's unreachable banners count the workflow steps that call
    the server (`Hub.Numbers.server_steps/2`, one read for every server that is down).
  - The Control room's Tool calls a minute (`Control.Page.tool_calls/2`: the steps' and the hub's
    calls, two aggregates) and its map's MCP hub boxes (`Control.Page.hub_servers/1`: the site's
    outside servers by health, then the CMS's own sources) are real; model calls, providers,
    skills, knowledge, checks and evals stay samples.

## Open

- TODO.md, MCP hub: "The log keeps 30 days." and the Connect tab's bare `/mcp/<key>` wait for the
  strict-fixes lane to leave `hub/mcp_tabs.ex`; the waiting steps are counted from drafts only.
- Not checked in Chrome: the :4030 server runs local master. After the cherry-pick: turn `dev`
  off and on as a master (All sites and one site) and a site admin, two tabs, the Tools and People
  numbers, a client's tile, a down server, the Control room.

## Gotchas

- The All sites value sits in the settings memory, which a test's rollback does not clear: tests
  that write one delete it in `on_exit` (FRICTION.md).
- The commit hook builds the sibling `mishka_cms_core`; another lane's half-written file there
  stops it (FRICTION.md).
- `mix.lock` in the worktree is the main checkout's copy, never staged.
