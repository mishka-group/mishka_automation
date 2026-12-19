# Handoff: a master's tools, the call drawer, a closed site and the fixed MCP (2026-12-18)

Branch `fix/hub-key-window`, PR #212, part of #188. The main checkout is on this branch; its
unstaged `mix.lock` is the owner's and stays out of commits. Four fixes from the owner's test
reports (`_owner_answers/investigate-11-12.md` item 12, `verify-haiku-e2e.md` rows 1 and 3,
`verify-0-findings.md` rows 2 and 3).

## What was wrong

1. **H1.** A site admin was offered the 131 tools only a master may run (`open_to: :master`) in
   the tools picker, the hub's and an MCP's counts and the Library, and a save that named one
   was kept.
2. **Item 12 and H3.** The call drawer was written three times (hub page, One client, none on an
   MCP's Calls tab); on All sites a master's press read the call on no tenant and the error was
   swallowed, so the drawer stayed shut. It showed neither the key nor who the call acted as.
3. **V1.** A site with no hub (Automation not set up, off, or its hub switch off) still offered
   New key and New MCP, and the servers card said "7 of 7 servers answer".
4. **V2.** A key window opened from an MCP showed the MCP as a greyed field; "Let it connect
   again" did not say the new key starts on the old key's MCP.

## Done

- `Catalog.seen_by/2`, `master_only/0`, `site_tools/2`, `site_library/2`: a master sees all, anyone
  else not a master's tool. Used by `Page.Facts.read/3`, `McpPage`, `RowRules.gets/3`,
  `Templates.ToolsPick` (the picker reads `state.current_user`), `Library.Page.tools/2`.
  `Validations.HubMcpTools` refuses a non-master's save with "Only a master may pick …".
- `MishkaAutomationWeb.Hub.Calls`: `read_one/2` (a master on All sites through `:master_get`,
  loading the client with `:master_of_calls`), `open/2`, `drawer/1`. Only Forbidden, NotFound or
  an invalid id is "This call could not be read."; anything else logs one warning. The three
  pages call it.
- `Auth.closed_reason/1` (`:not_installed | :off | :switched_off | nil`); `open?/1` is it `== nil`.
  The hub page drops `automation.hub.new_key`/`new_mcp` from its head and the MCPs card's New
  MCP, shows the `hub-closed` notice linking to Overview, and `Sections.health/2` says "Not
  reachable: Automation is not on".
- `KeyWindow.for_mcp/4` carries the tool count; `group_free?/1` hides `group` (gervaz's
  `merge_defaults` still fills it, so the save keeps the MCP), the `fixed_mcp` notice draws the
  badge "popon · 4 tools" and "This key is for popon only. Start from the hub to make a key for
  another MCP." The reconnect window (`again`) says "It starts on the old key's MCP. You may pick
  another one."

Queries: H1, V1 and V2 add none (the catalogue is in memory, the switch in the settings cache).
The drawer: a master on All sites 1 read and 3 loads (client, person, site); one site 1 read and
2 loads.

## Checks

In the worktree `../mishka_automation_h1` (`MIX_TEST_PARTITION=h1`, `mix ash.codegen ci`):
`test/mishka_automation_web/hub_*_test.exs` and `settings_hub_open_test.exs` 438 pass,
`test/mishka_automation/hub` 431 pass; new `hub_master_tools_test`, `hub_call_drawer_test`,
`hub_closed_site_test`. Format, `compile --warnings-as-errors` (dev, test), credo `--strict`.

## Live on :4043 (own server, stopped after)

Master on local-store: picker "All 787"; qa-site-admin "All 668" (Automation 115 of 126, Blog
124 of 156, Mishka CMS 193 of 237, Documentation 117 of 146, File seller 92 of 95). The drawer
opens on the hub on one site and on All sites (with Site), and on Content's Calls tab, with
Which key and Open its page. site-admin@second.test on second.localhost: the notice, no New
key or New MCP, "Not reachable". popon's New key: the badge and the sentence; a key made there
lands on popon (revoked after). Pictures: `_owner_answers/done-hub-h1-12-shots/`. The master's
site pick is back on local-store.

## Next

- `TODO.md` MCP hub: whether Add a server and the setup lines go too on a closed site (owner).
- The `MishkaFileSeller.SidebarCounts` crash at boot (`:mishka_sites` ETS table not there yet)
  belongs to File seller, seen once in the server log.

## Second round: every site's numbers, a paused MCP, the person page, Archive (same day)

From `_owner_answers/investigate-11-12.md` item 11 and `verify-haiku-e2e.md` rows 2, 4, 7a, 7c.

- **Item 11.** `Hub.Numbers.scope/2` (a site's id, a master on All sites, or nil) feeds
  `of/3`, `by_group/3`, `calls_today/5`, `inside/3`; a master's scope reads the new
  `:master_numbers` action of `HubCall` and `HubClient` (`multitenancy :allow_global`,
  `TenantContext require_master: true`). The hero, the MCP cards, an MCP's tiles and Tools tab
  and the tool page's "On the MCP hub" count every site; "Pick a site to see its people and
  calls" is gone (the ways-in drawers keep "Pick a site to see its address"). A master's call
  that names another site with `site` is logged on that site (`Call.ran/6`). Content also holds
  the core's derived `runtime:page`, layout, component, error page and media tools
  (`Group.also`). A full group over `Full.budget/0` says search on the hub and the tool page
  (`Facts.groups_of/2` and `read/3` report `Full.as_listed/2`). The All-sites tool count is the
  union of what each active site offers.
- **H2.** `McpPage.read/3` builds a made MCP's group from its row (`Catalog.made_group/1`), so a
  paused MCP keeps its rules' verdicts; `what_gets/2` gives no tool while paused.
- **H4.** `People.Show` starts each panel when its tab shows (`@tab_panel`, `started`); a part's
  tab starts only the numbers.
- **H5.** An MCP's head says Archive; `/hub/mcps/file-seller` opens the File seller MCP like
  `/hub/mcps/file_seller` (`Catalog.group(key) || Catalog.at(nil, key)`).

- **Item 18.** The Connect box and the consent page's tool list scroll with
  `Components.thin_scroll/1` (no white track; the thumb shows on hover or focus).
- **Deps.** ash 3.42.1, ash_phoenix 2.3.27, lazy_html 0.1.17, sobelow 0.20.0, postgrex 0.23.1
  (0.23.0 retired), and `toml` named as a test dep; phoenix_live_view held at 1.2.16 (core 0.0.9
  on Hex, mishka-group/mishka_cms_core#223). igniter 0.9.0 cannot come yet: igniter_css asks
  for ~> 0.8.3.

Queries: the numbers on All sites are one query per count, as on one site. The person page on
an empty person: Agent access 39 to 34, Overview 33 to 29.

Since then the Library tool page counts every site for a master on All sites too (`2026-12-18-live-everywhere.md`).
