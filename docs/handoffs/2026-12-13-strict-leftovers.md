# Handoff: the strict door's leftovers (2026-12-13)

Branch `strict-leftovers` in the worktree `_wt_strict3`, on master `079f911f`, so it
fast-forwards. Not pushed. ADR 0025 is amended (points 11 to 13). Follows
`2026-12-13-strict-fixes.md`, whose live re-check passed every case and found the four leftovers
fixed here.

## Done

- **The reason label.** A refused input keeps one reason, `invalid`, and its kind in the row's
  `answer` beside the sentence (`HubCall.said/2`, read with `HubCall.refusal_kind/1`, made by
  `Hub.Strict.kind/2`): `unknown`, `value` or `long`. The Calls list and both drawers say
  "refused: a key the tool does not take", "refused: a value out of range or of the wrong type"
  or "refused: input too long" (`Hub.Cells.invalid_text/1`). Inside `Hub.Call` a refused input
  travels as `{:refused, {:invalid, kind, sentence}}` and still answers
  `{:refused, {:invalid, sentence}}`; `Call.refused_input/4` takes the kind.
- **No method.** A message with neither `method` nor `result` or `error` is "method is
  missing." (`-32600`, `400`, one warning; `Hub.Message.check/2`).
- **Malformed JSON.** `MishkaAutomationWeb.Hub.BodyParser`, a `Plug.Parsers` parser listed
  before `:json`, reads a body to `/mcp/<group>` up to 1 MiB and decodes it with `JSON.decode/1`
  (no raise, no `rescue`); both doors answer a body that is not JSON as `-32700` with
  `"id": null` and `400` after the key is known, one over the limit `413`, each with one
  warning. The suite's endpoint lists it.
- **Catalogue reads.** `find_tools`, `describe_tool`, `lua_docs` and `decision_status` leave no
  row by rule (ADR 0025 point 13, after ADR 0021); the hub page's call log says so under its
  title (`hub-calls-help`).

## Open

- The host must list the parser: TODO.md "host body parser" has the exact line, for when
  `mishka_automation` is a committed dependency of `mishka_cms`. Until then the host answers
  a malformed body with its plain `400`. Issue: to file.
- The MCP page's Calls tab (`hub/mcp_tabs.ex`) still says "Every call through this address";
  it was left to the `hub-pages` lane, which owns that page.
- Not checked by hand in Chrome against :4030.

## Gotchas

- An Elixir sigil with `(` delimiters ends at the first `)`: a `@doc ~s(...)` holding
  "(`said/2`)" does not compile, and the commit hook does not catch it (FRICTION row).
- The commit hook compiles `_build/dev`: copy it into a new worktree with `cp -Rc` first.
