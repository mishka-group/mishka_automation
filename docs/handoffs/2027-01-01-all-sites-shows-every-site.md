# Handoff: A master on All sites sees every site's data

2027-01-01, issue #448, part A: the Library, the MCP hub, the Control room, People, Trust and every page of one record.

- **Done**:
  - The page of one record opens for a master from any pick and says whose it is (`MishkaAutomationWeb.RecordSite`, `@whose`).
  - A **Site** filter on the tables of every site (`MishkaAutomation.Resources.Fragments.SiteFilter`, `PageFilters.site/1`).
  - The Library's "Used by" and "Calls", the hub's drawers, the people of an MCP, its rules and its call log are those of every site.
  - A try of a tool or of a step type takes its site in the window (`MishkaAutomationWeb.Control.SitePick`).
  - The Control room's map draws the providers by kind and the outside servers of every site.
- **Rules to keep**:
  - A list, a number or a map reads by `MishkaAutomation.Hub.Numbers.scope/2`: one site's id, or the master for every site. Nobody
    else gets every site.
  - An action takes its site from the record (`Scope.on_site/2`, `RuleRows.site_of_rule/2`), never from the browser's event.
  - Nothing reads once a site: the tests count the queries with two sites and with five.
  - `all_sites_pages_test.exs` opens every admin page as a master on All sites. A page that still asks to pick a site stands in
    `@asks_still`, which only gets shorter.
- **Files for agents**: `docs/agents/admin-pages.md`, `CHANGELOG.md`, `TODO.md`, ADR 0028 and 0042, guide 17 and `docs/mcp-hub.md`
  updated.
- **Guessed**: that on All sites the map draws one box a kind of provider, since a box a site would be dozens.
- **Next**: what stands once per site, with core's list of sites (`TODO.md`, "A master on All sites").
- **Questions for the owner**: none.
