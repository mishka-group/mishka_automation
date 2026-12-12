# Handoff: MCP hub, stages 0 to 4 (2026-12-12)

The work is on branch `lane/hub` in the worktree `../mishka_automation_hub`, made from local `master`. It is not pushed and not merged; the main session cherry-picks it. The plan is #169, with stages #170 to #186. The decisions are in ADR 0021.

## Done

- **Spike (#170).** ADR 0021 records the decisions:
  - Ash AI is the MCP server, in search mode with fixed tools.
  - ex_mcp is not added.
  - The OAuth sign-in comes later with ash_authentication_oauth2_server, and the hub checks the token's `tenant` claim itself.
  - Ask first answers at once; the call runs on the client's next `decision_status`.
- **SDK (#171).** The groups are `all`, `read`, `content`, `dev` and `account`.
  - `Hub.Tool`, `Hub.Group` and `Hub.Caller` are guarded_struct shapes.
  - `Hub.Catalog` gives `for`, `find` and `describe`, and reads no rows.
  - `Hooks.HubGroups` adds the groups.
  - Every hub event name and page key is in `MishkaAutomation.Events`.
  - `Test.HubToolCase` checks a tools plugin's contract.
- **Access keys (#172).**
  - `HubClient` (`mishka_automation_hub_clients`) keeps only the digest and prefix. The clear key comes back once on issue or rotate.
  - A key ends within 180 days, with a reminder in the bell 14 days before.
  - A key is read only unless a master makes it otherwise. It can act as another person of the site only for a maker who holds `hub:manage`.
  - `Hub.Auth.caller/2` reads one client row, gives every bad key the same refusal, and makes an address wait after 10 failures a minute.
  - Provision ships `…:automation:hub`, `…:hub:keys` and `…:hub:manage`.
- **Door (#173).**
  - `Tools.Run` is the one runner, shared with the tool step.
  - `Hub.Call.run/3` checks, in order: calls a minute, catalogue, Never, `"hub:checks"`, Ask first (`Wait :open_hub`, card class `hub`), then the action as the caller's person, then `"hub:call_sinks"`.
  - `Hub.Call.status/2` runs an approved call once.
  - `HubCall` (`mishka_automation_hub_calls`) is the log: redacted, kept 30 days, announced on `automation:<site>:hub`.
  - `Hub.Numbers` reads the counts in one query.
  - The action context has `shared.hub.client_name`, which the builder's History reads.
- **Server (#174).**
  - `POST /mcp/:group` goes to `HubController`, then `Hub.Protocol.AshAi`, which serves `HubDoor`'s six tools (`find_tools`, `describe_tool`, `call_tool`, `decision_status`, plus `lua_docs` and `lua_eval` stubs for #184).
  - Answers: a bad key gets 401 with `WWW-Authenticate: Bearer resource_metadata=…`; a foreign Origin 403; an unknown group, or Automation off, 404; too many failed sign-ins 429.
  - `/.well-known/oauth-protected-resource/mcp/:group` answers the metadata. The OAuth addresses answer 501 until #175.

## What the host needs at merge

- Migrations, made with `mix ash.codegen` in the host, for the tables `mishka_automation_hub_clients` and `mishka_automation_hub_calls`. `Wait` only gains the `:hub` purpose, which needs no column change.
- `mix compile --force` in the host, for the new `:api` routes (`/mcp/:group`, the well-known and OAuth placeholders).
- No core or builder change. The hub uses the core's Hammer table, its settings cache, `AccessPermissions.beyond/2` and `Redactor`.

## Open

- #174: try it with Claude Code or the MCP Inspector on :4030 after the merge (Haiku), with three keys: a master's, a site admin's, and a second site's on its own address.
- In TODO.md:
  - the key-ending notice links to the hub page that is not built yet (#181);
  - the `agent` kind and the OAuth addresses (#175);
  - a site user cannot answer their agent's Ask first card without the decision area (#176);
  - code mode is a stub (#184).
- The hub pages' live routes are not in `routes.ex` yet. A live route needs its LiveView module, so #181 and #182 add them.

## Gotchas

- The worktree's `deps` is a symlink to the main clone's, and `mix.lock` was copied in. Never commit either.
- `mix ash.gen.resource` changed `mix.exs` and the deps; it was reverted (FRICTION.md).
- Use `MIX_ENV=test MIX_TEST_PARTITION=_hub` for tests, and `MIX_ENV=test mix format`.
- Tests that mark Automation installed are `async: false`, because the settings cache refreshes from its own process.
- `.formatter.exs` now imports `:ash_ai`, so `tool :x, R, :a` keeps its no-parens form.
