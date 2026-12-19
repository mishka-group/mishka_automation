# Handoff: the door's own error codes, a down server's live steps, the Reject window's tone (2026-12-18)

Made on a side branch from `fix/hub-key-window` (PR #212) and cherry-picked onto it. Issues:
#201, #202, #199, #213.

## Done

- **One error shape for the door's own argument checks (#201, #202).** `Hub.Call.run/4` answers
  an argument the door refused as `{:refused, {:invalid, sentence, table}}`; the table comes from
  the check itself (`Hub.Error.invalid/3`, `Hub.Error.refusal/2` for a guarded_struct shape):
  `unknown_key` with the keys as sent (`input.<key>` inside the wrapper, at most ten),
  `unknown_field` on `fields`, `out_of_range` / `too_long` on the option, and `not_found` on
  `site` or on `id` for a twin's record of another site. `Hub.Strict.invalid/2` moved to
  `Hub.Error.refusal/2`. A dry run still answers `{:invalid, sentence}` (only the Library's Try
  reads it). No query added.
- **A down server's waiting steps (#199).** `Hub.Numbers.server_steps/2` joins
  `live_version.definition` into its one read (`Ash.Query.calculate/4` with an expression) and
  counts a published workflow's live version; a workflow never published counts its draft.
- **The Reject window's tone (#213).** `UIAdapter.window/1` takes the stock window's `tone`
  (default `:info`, the indigo); the Reject window is `:danger` with a `:danger` submit button.
  Ask for changes keeps the indigo of its answer; Raise anyway's question was already `:danger`.

## Checks

Tests: `call_arguments_test`, `derived_tools_test`, `lua_surface_test`, `strict_test`,
`page_numbers_test`, `decisions_page_test` and every test that matches a door refusal (the
3-tuple), all green with `MIX_TEST_PARTITION=_gx` on the sibling core (PR #225) and gervaz (PR
#75). Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files.

## Open

- `TODO.md` "An action's own error codes are read from Ash AI's text": Ash AI rescues the Ash
  error and hands its text (`AshAi.Tool.Execution.run/4`), so the door cannot pass the error to
  `AshLua.Encoder.encode_error/1` without an Ash AI change upstream.
- The hands-on checks: Haiku in Chrome on the hub's Rules section (#201) and every hub page and
  tab as a master and a site admin (#199); a real agent client (Claude Code or the MCP
  Inspector) for the Lua round trip of #202.
