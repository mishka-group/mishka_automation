<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Outside servers are checked in their own protocol version, and Try it has fields (#321)

## Where things are

- `hub/servers/mcp.ex` `check/2`: a server of revision 2026-07-28 is asked `server/discover`, an
  older one `ping`. JSON-RPC `-32601` is an answer. `hub/servers.ex` `counted/3`: a call answered
  with an error of the protocol closes the breaker.
- `test/outside_server.ex`: `version:` picks the revision, `without:` takes methods away,
  `status: :hang` never answers. It answers only the methods its revision has.
- `hub/__page/tool_inputs.ex`: a tool's input schema as fields and the check of what was typed;
  `hub/__page/tool_args.ex`: the gervaz form over it. The hub's Try it (`hub/tryout.ex`) and a
  changing tool's (`hub/tool_try.ex`) draw it with `Tryout.args_form/1`; the page hands the saved
  form back with `called/1`, since gervaz tells the page and not the part.
- `Hub.Catalog.standing/3`: why a tool a person opened by name is not offered. It adds a reason only
  for a tool they could use but for that; anything else stays `not_found`. `Tryout.why_not/1` has
  the words.
- `Hub.RuleRows` leaves out the rules of a removed server's tools. The rules are kept, so a server
  added again under the same prefix finds them.
- `Tools.needs_words/1`: a tool's permissions in words.
- An outside tool's page (`library/tool.ex` `on_its_site/2`): a master on All sites reads it as the
  admin of its site (`Hub.Servers.tool_site/2`, `AdminSite.acting/2`), picked by
  `Hub.Page.ToolSiteForm` when several sites have it. A link from a site's own record says whose:
  `Routes.tool_path/3`. `all_sites_walk_test.exs` follows every record link of the lists.

## Open

- A look in Chrome as a master and as a site admin: Try it with
  `https://learn.microsoft.com/api/mcp` (three tools, optional and needed fields), a tool set to
  Never, and a server that wants a person's sign-in.
- A field takes what its kind, list and bounds say; the rest of a schema (a pattern, a length, an
  object's own fields) is the server's to refuse.
