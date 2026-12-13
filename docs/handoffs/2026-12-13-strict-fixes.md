# Handoff: one shape and one row for every hub refusal (2026-12-13)

Branch `strict-fixes` in the worktree `_wt_strict2`, on master `27b6d3d0`, so it fast-forwards.
Not pushed. ADR 0025 is amended (points 6 to 10). Follows
`2026-12-13-strict-validation.md`, whose live check against the local CMS found the four problems
fixed here.

## Done

- **One shape.** Every refused tool input is a result with `isError: true` whose only text is the
  sentence, as the MCP spec (2025-11-25, Tools, "Error Handling") asks of input validation.
  `Hub.Call.run/4` answers `{:refused, {:invalid, sentence}}` (it was `{:failed, sentence}`);
  `HubDoor` returns `Hub.Strict.Refused` as its error and Ash AI says it through
  `AshAi.ToToolError`; the open MCP answers the same shape. Protocol errors stay as they were:
  `-32600`, `-32602` with `400`, and `413`; a refused message's error now always sends `"id"`,
  `null` when none was readable (`Hub.Protocol.refused/4`).
- **One row.** Each refused input is one `refused` row, reason `invalid`, its sentence kept as the
  answer (`HubCall.said/1`, read with `HubCall.refusal/1`) and shown in both call drawers
  (`hub-call-refusal`). A fixed tool's refused input (all six, `describe_tool` and `lua_eval`
  among them) writes it through `Hub.Call.refused_input/3`, after counting it against the calls a
  minute. A refused message (400, 413) leaves no row (ADR 0025 point 8 says why).
- **Wording.** `Hub.Strict.sentence/3` takes the shape and reads the field's `derives`: "limit
  must be a whole number from 0 to 10000.", "input.name is at most 200 letters.", "sort holds at
  most 20 items.", "filter is a JSON object or a list.". The unknown-key sentence fits what the
  tool takes (`Hub.Call.unknown/5`): own arguments and options, one of them, or nothing.
- **Code shape.** The code this lane touched follows the skill's "Pipes first, fewer names" and
  uses Elixir's `JSON` instead of `Jason` (the rest of the repo moves in its own lane).
- **Batch warning.** `Hub.Message.check/2` refuses a batch on protocol 2025-06-18 or later at the
  door, with one warning. The open MCP's 415, 413 and batch refusals warn too.

## Open

- The Refused tile counts refused and failed calls (`Hub.Numbers` as documented): the owner may
  want failed calls out of it (FRICTION row, decided for now).
- Not checked by hand in Chrome against :4030: the drawers and the tile are covered by
  `hub_page_test`; a live recheck with a real key is the next step.

## Gotchas

- guarded_struct stops at an unknown key: a shape with an unknown key and a missing one says only
  the unknown one.
- `Hub.Strict.sentence/3` reads `GuardedStruct.Info.field/2`'s `__derive_ops__`; a guarded_struct
  release that renames it breaks the bounds (strict_test catches it).
- A worktree's suite needs `MIX_ENV=test mix ash.codegen setup < /dev/null` before `ash.setup`
  (FRICTION, 2026-12-05).
