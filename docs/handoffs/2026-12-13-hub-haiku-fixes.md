# Handoff: the hub's Haiku findings and each site's own address (2026-12-13)

On local master, not pushed. Eleven findings of a Haiku check of `/admin/dashboard/automation/hub`,
then the coordinator's "each site has its own MCP address".

## Done

- Tab links of an MCP page name `?site=` once (`2f22fdfa`).
- A known key refused at the door writes one `:refused` call row a minute with revoked, ended or
  not allowed (`745e83d6`). An unknown token is not logged (FRICTION row).
- A tool of a full-mode group shows "in your client: <wire name>" (`ab6937cd`).
- A client row labels its MCP as "MCP" (`da64f9ea`); inside server rows say "See its tools"
  (`31b3b1c2`); Pause and Resume everywhere in the hub (`2b9b738e`).
- A tool page on All sites shows its call tiles as one site's to pick (`2a4c4f9e`); the MCP cards
  say whose tools they count (`9bdbf74d`).
- Guard tests, no change needed: the New MCP window's keys (`d3e694c6`), the Clients counts
  (`b71a0ad6`). Why for Never vs Runs alone follows the 2026-12-11 rule.
- Every hub address is the site's own host (`Hub.Page.Facts.origin/1` over `site_url/2`), on All
  sites the master site's with a "Master site" badge (`Hub.Cells.master_site/1`) (`0f32ec02`).
  `MishkaAutomationWeb.Helpers.origin/1` is gone. `HubPageCase.hub_address/2` for tests.
- The hub page follows the site's tool settings and reads its counts again (`be7a2b9d`).

## Open

- The :4030 server runs older code until the host recompiles (`mix compile --force` in mishka_cms
  or a restart by the owner); then check the address card on All sites, on `second-store`
  (`second.localhost`), and as a site admin.
- The MCP page and a client page do not follow tool settings yet; only the hub page and the Library.
