# Handoff: strict validation at every door of the MCP hub (2026-12-13)

Branch `strict-validation` in the worktree `_wt_strict`, on master `fcd73e39`, so it
fast-forwards. Not pushed. ADR 0025. The owner decided that a key beside a call's `input` is
refused (the FRICTION row of 2026-12-13 is closed with it).

## Done

- **Beside input.** `Hub.Tool.arranged/2` answers `{:beside, keys}`; `Hub.Call` turns it into
  "status was sent beside input. Put every argument inside input."; `_meta` passes. A tool's
  options are `Hub.Tool.Options` (limit/offset 0..10000, filter object or list, sort ≤ 20,
  after/before, result_type). The open MCP refuses limit > 20 and offset > 500 (`Hub.Open.Paging`).
- **The envelope.** `Hub.Message` checks every message to `/mcp/<group>` (signed in after the
  sign-in, and the open door) against the schema's shapes; a signed-in body is at most 1 MiB (413).
- **Fixed tools.** `Hub.DoorInput` checks find_tools, describe_tool, call_tool, decision_status,
  lua_docs and lua_eval through Ash AI's `tool_argument_transformer` and the open MCP's flat ones.
- **OAuth.** `Hub.OAuth.Request` bounds token, revoke, register and the consent page's query;
  unknown parameters pass (RFC 6749, RFC 7591).
- **Outside servers.** `Hub.Servers.Definition` checks each listed tool; deep structured data is
  left out with a line; a sign-in's way back with a state over 2048 letters is unknown before any
  read.

## Open

- The host's `Plug.Parsers` (8 MB) parses before the 1 MiB check: TODO.md line, issue to file.
- AdminHomeTest and PluginPageTest "event words" fail on master too (FRICTION row).
- Not checked by hand in Chrome or with a real agent against :4030: the unit and door tests carry
  the real clients' initialize shapes.

## Gotchas

- guarded_struct's `hint:` does not reach a plain field's error: sentences come from the error's
  action in `Hub.Strict.sentence/2`.
- `Localized.plain/3` with number bindings needs the app started: the sentences pass numbers as
  text.
