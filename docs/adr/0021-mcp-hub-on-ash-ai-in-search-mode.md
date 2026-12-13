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
  sees the six fixed tools.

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
