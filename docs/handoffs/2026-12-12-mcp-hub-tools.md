# Handoff: MCP hub tools, #177 to #180 (2026-12-12)

The work is on branch `lane/hub-tools` in the worktree `../mishka_automation_hub_tools`, rebased on local `master`. It is not pushed and not merged; the main session cherry-picks it. It needs one core commit on `feat/automation-work`: `f727af00` (the redactor keeps no password, token, key or cookie).

## Done

- **The door runs what it describes.** `Hub.Tool.ash_tool/1` builds the `AshAi.Tool` that `describe_tool` shows (`Hub.Tool.schema/1`) and `call_tool` runs (`AshAi.Tools.execute/4`): inputs under `input`, a record to change by `id`, a read's `filter`, `sort`, `limit`, `offset`, `result_type`. A read answers `records` and `more`; a read of one record (`get_by`) answers `record`. ADR 0021 is amended.
- **Live-test fixes.** A failed call answers one short sentence, never a stack. A password, token, key or cookie in a call's arguments is never logged, shown on its card or broadcast (core `Redactor.secret?/1`), and the call still runs with it. `decision_status` of another client's call or none answers `call_not_found`. The dev database's leaked card is expired and its log rows blanked.
- **Speed.** `Tools` read each resource's application with `Application.get_application/1`, a scan of every loaded application twice a tool. It now reads the resource's `otp_app` from its DSL: `Catalog.tools/0` went from 4.7 ms to 0.4 ms, one door read from 7.2 ms to 2.5 ms. Nothing is cached, so an install still changes the hub at once.
- **#177, Automation's own tools** (`Hooks.HubTools`): `workflows.list`, `workflows.read`, `runs.read`, `workflows.draft` (`save_draft` only), `workflows.dry_run` (`Run :start` with `sandbox` and `draft` fixed) and `runs.start` (asks first by default). They are in `dev` and `all`, the reads also in `read`. A run the hub starts is a bot's, named after the agent's client (`Changes.HubStart`); a call from a run (`Caller.origin`) cannot start its own workflow again nor go past the site's depth.
- **#178, content.** Runtime and builder tools are in `content`, their reads in `read`. The builder's tools are offered on every site: only an extension a site installs must be on there. A generic `read_…` action is a read. Tools that write a page in one language take `language` and say so.
- **#179, builder.** `builder:document:undo` takes back `builder:document:apply`, so an apply runs alone. Through the hub, an apply writes a draft naming the agent in History and the undo puts it back byte for byte.
- **#180, buyers.** The `account` group offers only reads (`reads_only`), so a buyer's key never gets a tool that changes anything, even when the action's policy would let them. A caller whose user is of another site finds no tool. The store's own issue is filed in its repo with the plugin's code.
- **Test kit.** `use MishkaAutomation.Test.HubToolCase` imports `people!/2`, `call_tool/3`, `assert_allowed/1`, `assert_denied/1` and `record_ids/1` (and `caller/3`), so an extension proves who may use its tool in a few lines. The contract checks that each fixed input is the action's.

## Tests

`test/mishka_automation/hub/`: `call_arguments_test`, `content_tools_test`, `automation_tools_test`, `buyer_tools_test` (a test shop on ETS, `test/support/hub_shop.ex`), plus the changed `call_test` and the Lua tests. The core's `redactor_test` has a `secret?/1` block.

## What the host needs at merge

- `mix compile --force` (new hub tools plugin in `MishkaAutomation.Application`).
- No migration: `Run` and `Workflow` keep their columns; the test shop is ETS.
- The core commit `f727af00`.

## Open

- A hub-only tool has no row on the Library page, so a site cannot set its policy there (TODO.md, #177).
- Blog and Document are not dependencies of Automation, so their read tools (`blog:collection:read`, `document:*:read`) are checked only in the host.
- Haiku boxes of #177 to #180 stay open.
