# Handoff: the MCP hub's security review (#186) (2026-12-13)

Branch `lane/hub-sec` in the worktree `mishka_automation_hub_sec`, on top of master `572e4623`. Not merged, not pushed; the main session cherry-picks it. Every threat of #169 was matched to a test, and a test was written red first where none proved it.

## Done

- **Sign-in** (`Hub.Auth`): a key made to act as another person is checked against its maker on every sign-in (still of the site, holds the manage area, holds all the person holds); the failed-sign-in limit no longer locks out a good key behind a shared address.
- **The door**: `find_tools`, `describe_tool`, `decision_status` and `lua_docs` count against a client's calls a minute; an asked call's arguments wait sealed (`Settings.seal/2`), and an approved call passes the catalogue, Never and the checks again.
- **What leaves the hub**: a client's broadcast has no key digest and no clear key; an outside server's key goes only to the origin and header it was given for, and a person's sign-in only to its own server; an outside server's error text is named as that server's words.
- **OAuth consent page**: `cache-control: no-store`; framing was already `frame-ancestors 'self'`.
- **Tests added**: open redirect (`//evil`, userinfo, `javascript:`, query, the sign-in way back), consent CSRF and a changed sealed request, a refresh token of another site, more SSRF hosts, byte-for-byte refusals, a gone person's agent, and the cross-site check over outside servers and sign-ins.
- **Docs**: `docs/hub-plugins.md` (ExDoc extra: one hook per hub event and its test kit), ADR 0021's amendment of 2026-12-13 (#186), GLOSSARY (Maker, Sealed pending call, Kept where it was given), `docs/agents/jido.md` (why not `jido_mcp`, `ex_mcp`, `anubis_mcp`).

## Checks

- The touched suites (`test/mishka_automation/hub/`, `hub_client_test`, `hub_server_test`, `hub_oauth_test`, `hub_lua_server_test`, `agent_access_page_test`, `hub_outside_page_test`, `cross_site_test`): pass, except the ones below.
- `hub_page_test` lines 87 and the "what one client may call" test fail on master too; the hub page lane fixes them.
- Three `servers_test` tests and one `tool_call_test` fail only with the main tree's uncommitted `mix.lock` (gettext bidi marks): FRICTION.md, 2026-12-13.
- `MIX_ENV=test mix compile --warnings-as-errors` and `mix format --check-formatted`: clean.

## Guessed

- FRICTION.md, 2026-12-13: the consent test's CSRF (`ConnTest` skips it) and the lock's bidi marks.

## Next

- The TODO.md lines under "MCP hub" for #186: an outside tool's own `readOnlyHint`, its description in `find_tools`, no rate limit of their own on `/oauth/authorize` and `/oauth/token`.
- The Haiku checks in Chrome on `http://localhost:4030` and a Claude Code connection (`claude mcp add --transport http`) with a key and with OAuth.
