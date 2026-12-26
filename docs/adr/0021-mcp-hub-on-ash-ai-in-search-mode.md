# 21. The MCP hub is served by Ash AI in search mode, behind our own sign-in and door

2026-12-12. Issue #170 (the spike of the plan #169), with the library research on #1 and the
owner's answers on #169.

## Why

The hub (#169) needs an MCP server that answers each request as one user on one site, a tool
list that comes from installed extensions while running, and a sign-in for agents. Three
libraries could carry it (Ash AI 1.5.6, ex_mcp 1.8.2, anubis_mcp 2.2.0), and one OAuth server
(`ash_authentication_oauth2_server` 0.5.0). The spike ran a throwaway test against Ash AI in this
repo's suite (a scratch file, not committed) and read the other two
packages' source.

## The decision

1. **Ash AI serves the hub, in search mode.** `AshAi.Mcp.Server.handle_post/4` reads the actor,
   the tenant and the context from the conn on every request (`deps/ash_ai/lib/ash_ai/mcp/server.ex:66-80`).
   The spike set them per request on two site hosts and each call answered with its own user and
   site. Its tool list is fixed at the call (`tools/1`, `server.ex:1796`), so the hub lists only
   its own fixed tools, generic actions of `MishkaAutomation.HubDoor`: `find_tools`,
   `describe_tool`, `call_tool`, `decision_status`, later `lua_docs` and `lua_eval`. The real
   tools are found while running (`MishkaAutomation.Hub.Catalog`) and called through the door
   (`MishkaAutomation.Hub.Call`). Ash AI's own `can?` check of each fixed tool runs with
   `run_queries?: false`, so listing them reads nothing.
2. **The hub's facts travel in the shared context**: `context: %{shared: %{hub: %{client_id,
   group, read_only}}}`. Ash hands the shared context to every nested action (ADR 0015), so a
   change the call makes knows it came from the hub, and the door reads it back
   (`source_context.shared.hub`, seen in the spike).
3. **A real tool runs as an Ash action, not as an Ash AI tool.** An `AshAi.Tool` built while
   running for any operation gets a full input schema (`AshAi.Tools.parameter_schema/2`) and runs
   (`AshAi.Tools.execute/4`) as the actor: the spike's read answered the actor's own rows and
   none of another site, and a create by a user without the permission was "forbidden". The door
   still calls the action itself (`MishkaAutomation.Tools.Run`, shared with the tool step), so a
   hub call and a workflow's call obey the same rules and answer the same shape;
   `describe_tool` uses `parameter_schema/2` for the input schema a client sees.
   **Changed on 2026-12-12 (live test of stages 0 to 4):** `describe_tool` showed Ash AI's
   schema (`input`, `filter`, `sort`, `limit`, `offset`, `result_type`) while the door handed
   the arguments to `Tools.Run` as action inputs, so no client could filter, sort or page a read.
   The door now runs the same `AshAi.Tool` it describes (`Hub.Tool.ash_tool/1`,
   `AshAi.Tools.execute/4`): what a client is told is what a call takes. `Tools.Run` stays the
   workflow tool step's runner; both run the same action as the same person and site.
4. **ex_mcp is not added now.** Its `ExMCP.HttpPlug` does take `handler_opts` as a function of the
   conn (`http_plug.ex:1037-1055`), with no listener of its own when forwarded from Phoenix, but
   the package starts twelve processes of its own (`application.ex:15-46`), every
   initialize-based request goes through one global `ExMCP.SessionManager` `GenServer.call`
   (`session_manager.ex:175-227`, a queue on the hot path), and it brings `cowboy`,
   `plug_cowboy`, `mint`, `mint_web_socket`, `ex_json_schema` and `jose` into the host. Stage 15
   (#185, full lists, `list_changed`, long calls) first tries the small upstream change to Ash
   AI (`tools:` as a function of the request); ex_mcp stays the fallback behind
   `MishkaAutomation.Hub.Protocol`.
5. **Agents sign in with `ash_authentication_oauth2_server`** (stage 5, #175). Its issuer, resource
   address and signing secret are `AshAuthentication.Secret`s resolved with `%{tenant: site_id}`
   (`lib/ash_authentication/oauth2_server/jwt.ex:56-85`), so each site has its own issuer and
   resource address from its host. Verifying a token reads the signing secret with no context
   (`jwt.ex:123`) and checks the issuer and audience against the token's own `tenant` claim
   (`jwt.ex:127-148`): a token of site A sent to site B's host verifies. **The hub must compare the
   claim's site with the host's site itself** (`MishkaAutomation.Hub.Auth`), as it does for a key.
   The core gives nothing new: an Automation secret module derives the signing key from the
   server's secret with its own salt.
6. **Ask first answers at once.** A call that must ask opens a Decisions card
   (`MishkaAutomation.Wait :open_hub`, no run, as an alert's card) and answers right away with the
   card's id and "waiting". The client then calls `decision_status`. Once the card is approved,
   the first `decision_status` of the same client runs the call, once (an atomic claim of the
   call's log row), as the caller of that moment, re-checked by the whole door. No process
   waits, no actor is stored, and a person who lost a permission meanwhile is refused.
7. **Tool names.** The MCP specification allows `A-Z a-z 0-9 _ - .`, 1 to 128 characters; the
   Anthropic API (Claude Code prefixes `mcp__<server>__`) and OpenAI's function names (Codex)
   take `^[a-zA-Z0-9_-]{1,64}$`. In search mode only the fixed tools are names on the wire, all
   lower-case words with `_`; the CMS's names (`blog:blog_post:publish`) travel as arguments.
   Stage 15's full lists write `:` as `__`.
8. **The permission surface is the dashboard's.** A tool's `needs` are the operation's
   `visibility` names; the hub asks them on the dashboard surface, as the tool step does, so a
   person who may use a tool on the dashboard may use it through the hub. The admin API surface
   (`admin_surface: :api`) is not used.

## Consequences

- Nothing in the core changes for stages 1 to 4.
- One find costs no query beyond the sign-in (the catalogue reads only the settings cache); a
  call costs the sign-in's reads, the action's own queries and one log insert (counted in the
  door's and the server's tests).
- A tool built while running cannot be listed by Ash AI's `tools/list`; until stage 15 a client
  sees the fixed tools.

## Amendment, 2026-12-12 (#184)

`lua_docs` and `lua_eval` are code mode (`MishkaAutomation.Hub.Lua`): the script runs in the
Automation script sandbox (ADR 0013) with no ash_lua action, and its one way to a tool is
`hub.call`, which passes `Hub.Call.run/3` as the caller. A site with Lua off lists the four other
fixed tools only.

## Amendment, 2026-12-13 (#183)

Outside MCP servers are rows of a site (`MishkaAutomation.HubServer`), so the catalogue now reads
one query, the site's servers that are not removed, and a second, the person's sign-ins, only when
one of them needs each person's own sign-in. A find still reads nothing else. Their tools are
`Hub.Tool`s named `outside:<prefix>:<tool>` whose action is `HubServer :call_tool`: the door runs
them like every other tool (limit, catalogue, policy, checks, Ask first, one log row), and the
outside call itself goes through `AshAi.Mcp.Client` behind the server's own limits and circuit
breaker (`MishkaAutomation.Hub.Servers`). A workflow's tool step calls them through the same door
with `asked: true`, since the step already asked by the site's policy.


## Amendment, 2026-12-13 (#186, security review)

- **Sign-in.** A key made to act as another person is checked against its maker on every sign-in,
  not only when it was made: the maker must still be of the site (or a master), hold the hub's
  manage area and hold every permission the person holds. The rate limit on bad tokens counts
  failures only: a good key from an address that is slowed still signs in, so a shared address
  cannot be locked out by one bad agent.
- **Every fixed tool counts.** `find_tools`, `describe_tool`, `decision_status` and `lua_docs`
  count against a client's calls a minute, like `call_tool` and each `hub.call` of a script.
- **Ask first.** An asked call's arguments wait sealed in its row (`Settings.seal/2`); approved, it
  passes the catalogue, Never and the checks again as they stand then.
- **What leaves the hub.** A client's broadcast carries neither its key's digest nor a new key.
  An outside server's sealed key goes only to the origin and key header it was given for (an Edit
  that changes either needs a new key), and a person's sign-in only to its own server. An outside
  server's error text is named as that server's words, as its answers are.
- **The consent page** is never cached (`cache-control: no-store`) and cannot be framed by another
  site (`frame-ancestors 'self'`).
- **Library.** `jido_mcp` is retired; `docs/agents/jido.md` says why the hub is not on `ex_mcp` or
  `anubis_mcp`.

## Amendment, 2026-12-13 (#169 decision, #172, #185): who may let an agent change things, and full lists

**Write access.** A client may change things (`read_only: false`, OAuth `mcp:<group>:write`)
when the person who makes, rescopes or approves it is a master or staff of that site
(`Hub.Caller.staff_of?/2`: holds anything under `admin:dashboard`), checked in one place,
`Validations.HubWrites` (`:issue`, `:master_issue`, `:change_scope`), and on the consent page
(`write_for_staff/3`). This replaces "only a master": the door already runs every call as that
person on that one site, re-read on every request, so the cap is the person's own permissions and
nothing new; the master-only rule only kept a site admin from editing their own pages through an
agent. Site users stay read only (`:issue_own`, the `account` group's `reads_only`, and the consent
page, which gives their agent reading alone, whatever it asks for). Read only stays the default
everywhere. Not built, on purpose: a new permission, a "site users may write" switch, shorter write keys, a forced Ask first. The consent
page's promise was wrong ("asks you before a tool that changes something"): a change tool runs
alone unless the site set it to Ask first, so it now says that.

**The person picks what a sign-in may do (2026-12-26).** An agent that asks for `mcp:<group>` alone
got sign-ins that only read, and an agent that asks for every scope got write without its person
choosing it. The consent page now asks: "Only read" (picked) or "Also change things", shown only to
a master or staff who hold a tool there that changes something. The answer's scope takes the place
of the agent's in the sealed request, and the library then checks that request and issues the code
as it ships (OAuth lets a server give another scope than the one asked for, and the token's answer
names it). The answer gives write only while its person still holds such a tool, by the function the
page asks (`tools_of/1`), and `write_for_staff/3` is asked again on it. A client also asks for every
scope an MCP's own document lists, before it knows who signs in, so the page never refuses the write
word: it asks the person for what they may give, and the token says what that is. The document
of an MCP that only reads lists reading alone (`OAuth.scopes_of/1`).

**Full lists (#185), on Ash AI only.** `content`, `dev` and `read` are `mode: :full`
(`Hub.Protocol.Full`); `all` and `account` stay on search. Full mode wraps search mode: Ash AI
answers, a `register_before_send` adds the caller's tools (`Hub.Catalog.for/2`) to `tools/list`,
and a `tools/call` by a wire name is looked up in the caller's own list and rewritten to
`call_tool` before Ash AI reads it, so one door answers. Point 7's wire names write `:` as `__`
and also `.` as `-` (a `hub:tools` name may hold a `.`, which `^[a-zA-Z0-9_-]{1,64}$` does not
take); a name over 64 letters or shared by two tools is left out of the list and stays reachable
through `call_tool`. The list is computed on every request and Ash AI's `ttlMs` (2026-07-28
revision, 60 s) makes clients read it again, so a tool turned off is gone. The hub page counts a
full group's cost from the same definitions, as the person on the page. Point 4 is settled:

- **ex_mcp is dropped.** 1.8.2 (2026-12-07) is still the newest. It starts about twelve processes,
  puts one global `SessionManager` call on every request (against the no-`handle_call`-bottleneck
  rule) and brings six transport packages into every host; once full lists are on Ash AI it would
  give only a pushed notification and tasks. `Hub.Protocol` keeps it addable later.
- **A pushed `notifications/tools/list_changed` is dropped.** It needs a stream held open per
  connected agent (a process per connection); Ash AI answers `GET` with 405 and says
  `listChanged: false`, and the newest revision replaced the push with `ttlMs`.
- **A call that asks a person as an MCP task is dropped.** Ash AI has no tasks, few clients
  support them, and `decision_status` works in every client and every mode. Revisit when Ash AI
  ships tasks.
- **Sent upstream, not waited for:** `tools:` as a function of the request (`server.ex:1796`).
  When it is released, the `register_before_send` goes (`TODO.md`).

## Amendment, 2026-12-13 (#176, #182): every key is made in the admin

**Owner decision:** "All access of all users must be only in the admin." The signed-in visitor's
self-service page is gone: the `/account/agent-access` page, its `automation-agent-access` kit
block (and Automation's kit with it), the header's signed-in-only link, `Hub.Account`,
`HubClient :issue_own` with `Validations.HubOwnKey`, `Wait :own_hub_cards`, the hub page's
"Agent access page" card and "Your own agent access" button, the Overview's Doctor (it existed to
repair that page) and the two settings only own keys read (`automation.hub.site_user_keys`,
`automation.hub.site_user_days`). File seller's `/account/agents` page kind went with it.

Every key of every person, staff and site users, a store's buyers included, is made and managed by
an admin on the dashboard: New access key with "It acts as" (`:issue`, `:master_issue`,
`user_id`), the person's Agent access tab, and the client pages. A key acting as a site user stays
read only (`HubWrites`) and works only while the site lets its users in. What stays: the MCP
endpoints (`/mcp/*`), OAuth with the consent page (an agent still signs in as its person) and the
`Checks.OwnHubCard` bypass, so a person still answers their own agent's Ask first card where they
see it. The consent page now says the site's admins end a sign-in. No upgrade code: an existing
site's leftover page, component and header link are removed by hand.

## Amendment, 2026-12-14: who answers a hub card

**Found:** a master made a key in the builder's Connect dialog, its agent called an Ask first tool
on a site, and that site's admin could answer the card on Decisions and in the editor. The deck
rule (ADR 0007 point 5) lets a site's full admin, or anyone holding all of Automation, read and
answer every card of their site, and `Validations.MayAnswer` let them answer it. But point 6 runs
an approved call "as the caller", and a master's call runs as the master acting in the site
(ADR 0027 point 4), whose twin actions reach other sites. So a site admin could release a call
made with a master's rights, against AGENTS.md ("A step, a tool or an MCP call always acts with the
acting user's site and permissions, never more").

**Now:** `Hub.Call` keeps the person the call acts as in the card (`decision.acts_as`). Someone
else answers the card only when they reach that person's site (a master; for a site user's card, a
user of the same site) and hold at least that person's permissions
(`AccessPermissions.beyond/2` leaves nothing), on top of the rule they already passed
(`Validations.MayAnswer.locked/3`, asked by `may?/4`). So:

- a master's card is answered by that master, or by another master holding at least their rights,
  never by a site's admin; a card with no `acts_as`, or whose person is gone, only a master answers;
- a site user's card is answered by them, a master with at least their rights, or a user of their
  site with at least their rights; the deciders the card names for a person who cannot open
  Decisions still answer when they hold at least that person's rights (a buyer with none: always);
- an agent never answers, whoever it acts as: `agent_rules` keeps `:answer` for a person.

The card is still read by whoever read it before (the deck's filter is unchanged). Decisions shows
it read only, with the sentence where its answers would be ("Only a master can answer this one: the agent asks as somebody who is not of this site."),
"Who may answer" and Give count the same rule (`Decisions.People.may_answer/3`), and the builder's
`"builder:agent:cards"` hands each card a `locked` sentence; `"builder:agent:answer"` refuses
with it. A refused answer says the same sentence everywhere. Common practice: an approval never
lets a person with fewer rights release an action done under a stronger identity (sudo asks the
target user's or an admin's password, a pull request's approval needs write access). Costs one
read of the person a card acts as per answer and per chosen card (none for one's own card), and
one for all of an editor's cards.

## Amendment, 2026-12-23 (#13): an agent and its own waiting question

Two more fixed tools, `decision_add_line` and `decision_take_back` (`Hub.AskedCard`). They are
fixed tools, not tools of the catalogue, because they take the call id `call_tool` answered, as
`decision_status` does: an agent of any group asks, so an agent of every group needs them, a site's
rules must not make taking a question back ask a question, and they reach only what the caller
itself asked. They cost a client's context two short descriptions.
