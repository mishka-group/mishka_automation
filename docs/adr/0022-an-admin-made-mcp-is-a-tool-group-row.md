# 22. An admin-made MCP is a tool group row

2026-12-13. The owner's ask on #169 ("create an MCP … which has a b c tools and another c d x
tools and access, and assign them for a user"), the plan comment on #169
(<https://github.com/mishka-group/mishka_automation/issues/169#issuecomment-7667486514>) and its
build issue #188, stages 1 to 3.

## Why

The hub's addresses came only from code (`MishkaAutomation.Hooks.HubGroups`: `all`, `read`,
`content`, `dev`, `account`), and a key could only pick one of them. An admin could not make an
address of their own, choose its tools, or say who may use it.

## The decision

1. **A new resource, one site each.** `MishkaAutomation.HubMcp` (`mishka_automation_hub_mcps`):
   `key` (its address `/mcp/<key>`, its keys' `group` and its scope `mcp:<key>`; small letters,
   digits, `_` and `-` from a letter on, with no `-` at the end or two together, as a key's name
   (owner, 2026-12-13); never changed, unique on a site, never a group in code's key or address),
   `name` (80 letters at most), `summary`, `tools` (1 to
   200 names, picked by name: the Library's, `"hub:tools"`' and the site's outside servers'),
   `reads_only` (on by default), `access` and `paused_at`. Not `HubClient` (one key), not
   `HubServer` (one server), not a setting (no list of people, no live updates).
2. **The same group, the same path.** A live row becomes a `MishkaAutomation.Hub.Group` through a
   plugin on the existing `"hub:groups"` event, `MishkaAutomation.Hooks.HubMadeGroups` (priority
   90, after the groups in code). The event is now asked with the site and the one word looked
   for: `%{groups: [], site_id: site_id, only: key_or_nil}`, so any extension's plugin may answer
   per site with no new event. The group gets `holds: :picked` with `tools`, `access`, and
   `mcp_id` (nil for a group in code). The door, `Catalog.for/2`, `Hub.Call`, the protocols, the
   call log and the OAuth scope are unchanged. The way it lists its tools is derived, not kept:
   50 or fewer `:full`, more `:search`. A group in code with the same key wins (`uniq_by`), and a
   new MCP may not take one.
3. **Queries.** `Catalog.groups/1`, `group/2`, `at/2` and `holder/2` take the site. A group in
   code is answered before the plugin reads anything, so `/mcp/content` reads what it read before.
   A made MCP is one read of its row by the unique `(site_id, key)`, once a request: the door
   hands the struct to `Hub.Auth`, which puts it on the caller (`Caller.tool_group`), so the
   catalogue, the protocols and the door's fixed tools never read it again. A list of a site's
   groups is one query. `Catalog.groups/0` and `group/1` (no site) are the groups in code only.
4. **OAuth.** The library's scope list has no site (`server.scopes()`), and a made MCP's scope
   lives on one site. So `enforce_scopes?: false`, and the consent page is the one check:
   `OAuth.groups_of/2` resolves every word of the scope on the request's site, and an unknown word
   (`mcp:nope`, another site's MCP, any other scope) is `invalid_scope`. `scopes_supported` in
   both metadata documents is written from the site's groups (since 2026-12-26, its groups in code;
   a made MCP's scope stands in the document of its own address).
5. **Who may use it.** `access`: `staff` (default; a master, or anyone who holds something under
   `admin:dashboard`), `people` (rows of `MishkaAutomation.HubMcpPerson`, and a master) or
   `everyone` (every signed-in person of the site). A person who is not staff stays under the
   site user rules wherever they come in: only while the site has "Site users may connect agents"
   on, only tools open to site users, never a change (the catalogue now gives no change tool to
   anyone who is not staff, whatever their key says). The MCP's own choice replaces the per group
   switch in Limits. A `people` MCP costs one read more a request (the person's row on its list);
   the other modes none. Taken off the list, a person's key stops on its next call.
6. **A key's tools** are the MCP's tools ∩ what its person may use now (∩ the reads when the key
   or the MCP is read only). No per key tool picks.
7. **Removing** deletes the row and revokes every live key and sign-in of its address in the same
   action, through `HubClient :revoke` (so an agent's refresh tokens end too), with the reason
   "Its MCP was removed: …". The call log keeps its name; its list of people goes with it.
   Pausing answers 404 and keeps the keys.
8. **Archived, restored paused, deleted permanently** (2026-12-14). Delete archives the row
   (`AshArchival`); it waits under Archived, in the words the CMS's archived lists use. Restore
   brings it back **paused**, on purpose: its keys were revoked with it, so it answers nothing
   until an admin has looked it over, made new keys and pressed Resume, and an MCP an admin
   archived never comes back live for agents by one press. Delete permanently removes an archived
   one and its list of people: `:permanent_destroy` for the hub's manage area on its own site,
   `:master_permanent_destroy` for a master on any site (the question names the site).

## Not built yet

An MCP for all sites (stage 8) was dropped from #188's plan: "Copy to other sites" is a TODO.md
line. An MCP with no sign-in (stage 7, `access: :open`, with `calls_a_minute` and
`calls_a_minute_each`) is built: ADR 0024.

## The pages (stages 4 to 6, 2026-12-13)

The hub page's MCPs section draws the built-in groups as cards and the site's made ones in a gervaz
table (`HubMcp`'s `:hub_mcps` table, its numbers one calculation of two grouped reads,
`Hub.Numbers.by_group/3`); New MCP is `HubMcp`'s gervaz form. One MCP
(`/admin/dashboard/automation/hub/mcps/:key`, page key `automation.hub.mcp`) opens a built-in group
read only and a made one with its tabs as parts. The setup an agent needs for an address comes from
`MishkaAutomation.Hub.Connect` over the `"hub:connect"` event, one component on the hub page, the
MCP page and the shown-once key drawer.
