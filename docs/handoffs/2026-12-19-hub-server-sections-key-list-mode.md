# Handoff: whole outside servers in an MCP, and a key's own way of sending tools (2026-12-19)

Two MCP hub lines of TODO.md, built on `fix/hub-key-window` (PR #212) at 16623315, on the local
branch `todo/h` (worktree `../_todo_h`). ADR 0035 points 5 and 6 say what changed.

## Done

- **A whole outside server is a section.** `HubMcp.servers` (ids of its site's `HubServer`s) and
  `Hub.Group.servers`: `Group.holds?/2` takes a tool whose `server_id` is one of them, less the
  leave-outs, so a tool the server lists later joins by itself. `HubMadeGroups` carries it;
  `HubMcpTools` reads only the added ids (one query) and refuses one of another site or removed;
  the "nothing left" check reads the servers' tools once more only when the MCP holds servers;
  `HubMcpOpen` refuses servers on an open MCP. The form's "Whole outside servers" chips
  (`SectionsPick`, field `:servers`) read the site's servers once per site; `ToolsPick` greys a
  server's tools (`held_above?/2`). Migration: `mix ash.codegen hub_mcp_servers`.
- **A key may choose how its tools are sent.** `HubClient.list_mode`: nil (as its MCP says),
  `:search` or `:full`. `Hub.Auth` hands the caller `Group.listed_as(group, client.list_mode)`,
  and `HubController` picks the protocol from `caller.tool_group`, so `tools/list`, `find_tools`
  and the key's page follow the key. The key form and "Change its access" draw three cards
  (`KeyWindow.list_mode_options/0`). Migration: `mix ash.codegen hub_key_list_mode`.
- `UIAdapter.choice_cards/1` checks the `""` card when the value is empty (a nil attribute).
- `cross_site_test` tries another site's server on `HubMcp` `:add`/`:edit` and their master twins.

## Open

- The Chrome check of both forms as a master and a site admin, once the branch runs on :4030.

## Gotchas

- A choice card of value `""` stands for nil: Ash casts `""` to nil for an atom.
- `Rule.names?/2` patterns are whole segments: `outside:crm:*` works, `outside:crm:delete_*` does not.
