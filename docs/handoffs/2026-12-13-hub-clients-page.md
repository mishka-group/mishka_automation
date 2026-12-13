# Handoff: the hub's Clients card shows four, the rest on their own page (2026-12-13)

Branch `lane/clients` in the worktree `mishka_automation_clients`, on top of master `ef3b68c1`. Not pushed; to be cherry-picked onto local master.

## Done

- The Clients card of the MCP hub reads four clients (the ones connected now first, then the most recently used: the table's hidden `first` filter, `HubClientRows`) and ends with "See all N clients". The Connected now / All toggle and the `?clients=` address are gone; the card's table follows no realtime itself (`MishkaAutomationWeb.Live.on_realtime/2`), the hub page reads it again with its facts.
- New page `/admin/dashboard/automation/hub/clients` (`automation.hub.clients`, `Hub.Clients`, no menu entry, the hub stays marked): the same gervaz table with the chips All, Connected now, Active and Revoked (each counted by the State filter's `counts`, under the search) and a search by name or person; the address is `?state=&q=`. The Tryout's "Access keys" button opens it.
- The Clients table has no total any more (`show_total false`), so its reads count nothing.

## Tests

`hub_clients_page_test.exs` (card, its read in a few queries, the page's list, chips, search, isolation, realtime), plus `hub_page_test.exs` moved to the page.

## Open

- A browser pass in Chrome on :4030 (master, site admin, phone width) is still to do.
