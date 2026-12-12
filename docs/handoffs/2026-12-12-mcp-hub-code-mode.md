# Handoff: MCP hub code mode, stage 14 (2026-12-12)

The work is on branch `lane/hub-lua` in the worktree `../mishka_automation_hub_lua`, made from local `master`. It is not pushed and not merged; the main session cherry-picks it. The issue is #184, part of the plan #169.

## Done

- **`lua_eval(script)`** (`MishkaAutomation.Hub.Lua.eval/2`): one Lua script calls several hub tools in one round trip.
  - It runs through `MishkaAutomation.Script.run/2`, the same sandbox as a script step: its own process, the site's `scripts.max_ms` and `scripts.max_mb`, 200 nested calls, no `os`, `io`, `load` or `require`.
  - `Script.run/2` gained three options: `:manifest`, `:apis` and `:given`. The hub passes an empty ash_lua surface and one API module, so a hub script reaches no Automation action and no `"automation:script_api"` module.
  - Its one function is `hub.call(name, arguments)` (`MishkaAutomation.Hub.Lua.Api`). Each call goes through `Hub.Call.run/3` as the script's caller, so it gets the limit, the catalogue, Never, the checks, Ask first, the action's policies, the caller's site and its own log row.
  - The script counts as one call (`Hub.Call.room/2`, now public) and writes its own `lua_eval` row (`Hub.Call.log/4`, now public).
  - Ask first stops the script. The answer is `asked`, with the inner call's id for `decision_status` and every call before it. A `pcall` cannot carry on.
  - Every answer lists `calls` in order, also when a limit stopped the script. The script's process sends each call to the caller before it ends.
- **`lua_docs(name)`**: the guide and `Hub.Lua.tools/1`, which lists the caller's tools that run without asking. With a name, it gives that tool's JSON schema; any other name is `not_found`.
- **A site with Lua off** (`automation.scripts.enabled` false) lists four fixed tools (`Hub.Protocol.AshAi`), and `lua_eval` answers `refused`/`off`.
- **Telemetry**: `[:mishka_cms, :automation_hub, :lua]` is a span with `:outcome` and `:calls`.
- **Test kit for extension authors**: `MishkaAutomation.Test.HubLua` gives `caller/3`, `lua_eval/2`, `lua_docs/2`, `ran/1`, `assert_ran/2` and `assert_refused/3`. It runs through the real `HubDoor` action.
- **Tests**:
  - `test/mishka_automation/hub/lua_test.exs` (9 tests, red against the stub): two reads; outside the group, read only and Never; Ask first with `pcall`; `lua_docs`; another site; 200 calls; busy loop and huge text; no escape; Lua off.
  - `test/mishka_automation_web/hub_lua_server_test.exs` (2 tests): one `lua_eval` over `/mcp/all`, and the tool list with Lua off.

## Open

- #184's Haiku box: an agent asks "count my draft posts with one script" on :4030, and the call log shows the `lua_eval` row and its inner rows.
- TODO.md: a script killed between an inner call's commit and its log row leaves that call unlogged (#186).
- FRICTION.md: the door costs about 8 ms a call in the suite, because the catalogue is rebuilt on every call (#186).

## Gotchas

- `lua_docs` does not use `AshLua.Eval.docs/2`. ash_lua's runtime calls actions itself and would skip the door (FRICTION.md).
- The suite's migrations are gitignored. Run `MIX_ENV=test MIX_TEST_PARTITION=_lua mix ash.codegen setup` once in a fresh worktree.
- The commit hook compiles `_build/dev`. In a test-only worktree the first commit takes minutes.
- Use `MIX_ENV=test MIX_TEST_PARTITION=_lua` for tests. `deps` is a symlink and `mix.lock` is a copy: never commit either.
