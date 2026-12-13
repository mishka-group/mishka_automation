# Handoff: outside MCP servers and One server (#183, #66) (2026-12-13)

Branch `lane/hub-servers` in the worktree `mishka_automation_hub_servers`, on top of master `f826b243`. Not merged, not pushed. Built from #169 (the plan and the owner's answers), #183, #66 and the design board Server (`develop/mishka_automation_design/kit2/pages/Server.page`).

## Done

- **Outside servers** (`MishkaAutomation.HubServer`, table `mishka_automation_hub_servers`): one site's MCP server by address, its sign-in (`none`, `key` sealed with `Settings.seal/2`, `oauth` each person's own), tool names `outside:<prefix>:<tool>`, its group, a first-time rule (`by_risk`, `ask`, `off`) and its limits (calls a minute, give up after, stop after, try again after, shorten after).
  - The health is the row's own circuit breaker (`Changes.HubServerHealth`): `reading`, `healthy`, `slow`, `unreachable`, `paused`; failures count atomically; the `:check` job (every minute) and `:read_tools` (after a save) are AshOban triggers. Telemetry `[:mishka_cms, :automation_hub_server, :call | :read | :check | :health]`.
  - A person's OAuth sign-in is a `MishkaAutomation.HubSignIn` row (tokens and the pending sign-in sealed); `Hub.Servers.OAuthSignIn` is `AshAi.Mcp.OAuth`'s store. The client the authorization server registers is sealed on the server row.
  - The address: https only (http only for a developer-allowed host), no userinfo or fragment, nothing inside the network at save, and `AshAi.Mcp.NetworkPolicy` at every connect. Developer option: `config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: [...]` (the suite allows `localhost`).
- **The same door** (`Hub.Call`): an outside tool is a `Hub.Tool` (new fields `server_id`, `remote`, `input_schema`) whose action is `HubServer :call_tool` (`Actions.HubServerCall`, refuses another site). The answer reaches the model under `answer` with a note that it is data. `Hub.Call.run/4` takes `asked: true` for a caller that already asked.
- **The catalogue** reads the site's servers (one query, two with a per-person server): ADR 0021 amendment of 2026-12-13. A per-person server's tools show only to a person signed in there; paused and removed servers offer none.
- **Workflows and the Library**: `Tools.all/1` and `Tools.of/2` add the site's outside tools as their own source; `cms.tool_call` on an outside tool asks by the site's policy, then calls it through the door (`asked: true`).
- **Plugin point** `"hub:server_kinds"` (`%{kinds: [], auths: []}`), contracts `Hub.ServerKind` and `Hub.ServerAuth`; Automation's own in `Hooks.HubServerKinds` (`mcp`; `oauth`, `key`, `none`).
- **Pages**:
  - the hub's Add a server (a gervaz form of `HubServer`, four tabs) opens the new server's page;
  - the Servers section's Outside list is a live gervaz table (`Templates.HubServerRows`, `hub-outside-row`), counted by `Facts.outside/2`;
  - One server (`/admin/dashboard/automation/hub/servers/:id`, `live/admin/dashboard/hub/server.ex`): tabs Overview, Tools (with the site's policy, each linked to the Library), Sign-ins, Calls (the call log kept to `outside:<prefix>:`), Limits and safety; head Sign in, Check now, Refresh its tools, Edit (`:master_edit` / `:edit`), Pause / Turn it on, Remove (a reason is required). All parts of `automation.hub.server` on `"dashboard:page_parts"`.
  - `MishkaAutomationWeb.Hub.SignInController`: `/hub/servers/:id/sign_in` and `/hub/sign_in/back`.
- **Test kit**: `MishkaAutomation.Test.OutsideServer` (a real MCP server over TCP in one line; in `docs/testing-plugins.md`), and `open_hub(conn, :server, server)` in `HubPageCase`.

## Tests

`test/mishka_automation/hub/servers_test.exs` (17), `test/mishka_automation_web/hub_outside_page_test.exs` (8), three in `step_types/tool_call_test.exs`; `catalog_test` and `hub_page_test` changed for the one query and the Outside list.

## What the host needs

- Migrations for `mishka_automation_hub_servers` and `mishka_automation_hub_sign_ins`: `mix ash.codegen <name>` in the host (Automation gitignores them).
- `mix compile --force` for the new routes, and the Tailwind scan of the new templates.
- For local work against a server on the machine, the `private_hosts` option above (never in production).

## Open

- The TODO.md lines under the MCP hub: SSE transport, the API and bridge kinds, Undo of a removal, a run with no person on a per-person server, the OAuth sign-in tested end to end, Rotate key through Edit.
- The Haiku checks in Chrome on `http://localhost:4030` (unticked on #183 and #66).
- The lane used its own copy of `deps` (image 1.0, needed by the sibling core): see FRICTION.md, 2026-12-13.
