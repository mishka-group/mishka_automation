# 35. An MCP may hold whole extensions, and says how it sends its tools

2026-12-18. #188, owner items F2 and "the bar".

## Why

An admin who wanted an MCP of "Blog, Document and Migration, but not runtime" had to tick every
tool of those extensions by hand, up to 200, and tick again each time an extension added one. The
owner asked for an MCP that holds whole extensions, takes a tool an extension adds later by
itself, and whose Lua (`cms.*`) holds exactly its tools.

The hub card also drew a bar: a share of a fixed 32,000-token window. It nearly always read about
1% (most MCPs send the six-tool search kit) and looked like a limit when it was not one. The owner
asked for a plain word instead, and for the switch behind it to be changeable per site and per MCP.

## The decision

1. **Four more fields on `MishkaAutomation.HubMcp`.** `apps` (whole extensions, by app),
   `tool_groups` (whole groups, by a tool's `group` tag), `excludes` (names or patterns such as
   `runtime:*`, `MishkaAutomation.Hub.Rule.names?/2`, taken out of all three) and `master_tools`.
   With `tools`, an MCP holds its picks, every tool of its sections now and later, less its
   leave-outs. At least one of `tools`, `apps`, `tool_groups` is filled. "Core without runtime" is
   `apps: [:mishka_cms_core], excludes: ["runtime:*"]`.
2. **One rule for holding.** `MishkaAutomation.Hub.Group.holds?/2` answers for a group of
   `holds: :sections` as for every other group, so the door, the catalogue, the Lua tree, the
   pages and the counts agree with no second copy. `Catalog.made_names/2` is the list every count
   reads (the "Made here" row, the MCP's page, the key form).
3. **The master tick.** A section brings in a tool only a master may call (`open_to: :master`)
   only when `master_tools` is on, and only a master sets or changes it
   (`Validations.HubMcpTools`, `MishkaCmsCore.Accounts.AdminSite.master?/1`, so a master in a
   picked site still counts). The form draws the tick for a master only; a site admin's forged
   tick never saves.
4. **Open MCPs stay picked by name.** `Validations.HubMcpOpen` refuses `apps`, `tool_groups` and
   `master_tools` on an MCP open to anyone (ADR 0032): each of its tools is checked against what a
   master opened, one by one.
5. **A whole outside server is a section too.** `servers` lists the ids of the site's outside
   servers (`MishkaAutomation.HubServer`) an MCP holds whole: every tool a server lists, a tool
   it lists later too (`Hub.Tool`'s `server_id`), less the leave-outs. The form's "Whole outside
   servers" picker offers the site's servers; a server added to an MCP must be one of its site's,
   not removed (`Validations.HubMcpTools`, one read of the added ids). A server removed later
   stays on the row and offers nothing. Its tools are still pickable by name as before.
6. **How tools are sent: key, MCP, then site, then host.** A key may choose for itself
   (`MishkaAutomation.HubClient`'s `list_mode`: nil, the default, follows its MCP; `:search` or
   `:full` always, set on the key form and in "Change its access"): the door hands the key's
   group with that choice (`MishkaAutomation.Hub.Group.listed_as/2`, in
   `MishkaAutomation.Hub.Auth`), so the protocol, `tools/list`, `find_tools` and the key's page
   follow it. Each MCP has `list_mode`: `:auto` (the
   default), `:search` or `:full`. Auto sends the full list when the tools fit the site's tool
   list budget, else the search kit. The budget is the site setting
   `automation.hub.full_budget` (Settings, Limits; 0 is no limit), else the host's
   `:hub_full_budget`, else 32,000. `MishkaAutomation.Hub.Protocol.Full.as_listed/3` reads all
   three from memory. A sections MCP on Auto is a full-list candidate like any other: its budget
   decides, so it moves to search by itself as its extensions grow (the plan said always search;
   the budget already does that and lets a small section stay full).
7. **The card says the result.** The hub card and the "Made here" row say "Search" or "Full
   list", what an agent on it gets now. The bar and its token figures are gone.
8. **Lua follows the MCP.** The kept `cms.*` surface keys on the MCP's group (its sections and
   leave-outs) and on `Catalog.version/0`, so an MCP's edit and a tool an extension adds show in
   the tree at once. A tool outside the MCP is `not_found` in a script.

## What it costs

- No query: every check, count and chip reads the catalogue in memory. The made-groups read takes
  six more columns.
- A server section costs one read of the added server ids when an MCP is saved with new ones,
  and one read of the site's servers when the form's server picker first draws for a site or the
  "nothing left" check runs on an MCP with servers. The door reads the servers as it already did.
- A key's own `list_mode` is one more column of the key's row: no query.
- `Catalog.version/0` asks the installer for its compiled plugins on each surface read, as the
  catalogue already does on each of its reads.

## Kit

`MishkaAutomation.Test.HubLua.mcp!/2` and `MishkaAutomation.Test.HubToolCase.sections_mcp!/2`
make a sections MCP and a caller on it, so an extension's suite proves its tools are in one MCP's
tree and not in another's.
