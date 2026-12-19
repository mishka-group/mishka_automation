# Handoff: the Connect picks are tabs, not radios (2026-12-18)

Branch `fix/hub-key-window`, PR #212 (open), part of #188. Owner item 9. The main checkout is on
this branch; its unstaged `mix.lock` is the owner's and stays out of commits.

## What was wrong

The owner: under "Your agent" (Claude Code, Codex, OpenCode, Cursor, Any client) and "How it signs
in" the Connect tab drew radios, which read as access settings. They are not. `Hub.Connect` keeps
the two picks as the component's own state: nothing is read, saved or sent, and nothing at the
door looks at them. They only choose which setup text and snippet is shown, so any MCP client may
connect whichever is picked. The same component draws the hub overview's address card (dark), the
MCP page's Connect tab and the shown-once key drawer.

## Done

- `Hub.Connect`: "Your agent" is a tab list (`role=tablist`, selected tab marked, roving
  `tabindex`, `aria-controls` on the pane, the lines in a `role=tabpanel`) drawn by
  `Components.tabs/1`, the admin's own tabs. "How it signs in" became "Show setup for", a
  `Components.segmented/1` switch (`aria-pressed`) with the chosen way's sentence under the title.
  A line says "Any MCP client may connect. This only changes the instructions shown."
  (`hub-connect-any-client`). The dark look keeps its chips, now tabs too, and the way chips sit
  under the same "Show setup for" label.
- `Components.tabs/1` got `keys`, `focus`, `panel`, `label`, `list_class`, `tab_class`; the new
  `Components.arrow_target/3` maps ArrowLeft and ArrowRight to the next and previous value, wrapping.
- Keys: only the shown tab is in the tab order and carries `phx-keydown`; the key goes to the
  component (`connect_key`), which moves the shown agent and sets `focus`. The new shown tab is
  rendered as a new element (`-focus` id suffix) with `phx-mounted={JS.focus()}`, so the arrows keep
  going; a click sets `focus` off. No JS hook, no `.js` file, nothing inline (CSP stays).
- A pick stays a component event, not `JS` alone: the lines of every agent and way are not on the
  page (ten setups), so a client-only switch would mean drawing them all. No query, no site call.
- Docs: `docs/hub-plugins.md`, the MCP hub guide prose (section on Connect), `FRICTION.md` (two
  rows), `TODO.md` (the guide's Connect pictures predate the tabs).

## Checks

Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files. Tests
in a scratch copy `../mishka_automation_e9` (own `MIX_TEST_PARTITION=e9`, fresh
`mix ash.codegen ci`), removed after with its test database: `components_test.exs` (tabs with
arrow keys), `hub_mcp_page_test.exs` ("the agent tabs": tab list, any-client line, Show setup for,
arrows with wrap and focus, a click moves no focus), `hub_ui_test.exs`, `hub_mcps_test.exs`,
`hub_open_pages_test.exs`.

## Live (own server :4039, stopped after)

Master (local-store) and `qa-site-admin`: tabs on the Connect tab and the hub overview card, the
arrows move and wrap, the new tab keeps the keyboard focus, Tab then Enter on "With a key" works,
a click moves no focus, no `[error]` or `[warning]` in the server log. 375 px: the tabs wrap onto
two rows, no sideways scroll. Pictures in `_owner_answers/done-9-shots/`. The shown-once key
drawer was not opened live (it makes a real key); its one way means no "Show setup for", and its
tabs are the same component (tests).

## Gotchas

- Home and End are not wired: LiveView cannot stop the page scrolling on them (FRICTION).
- The host's code reloader does not recompile path deps: restart the server to see this change.
- A host server started on a fresh BEAM compiles every site's CSS first (44 sites here, many
  minutes); the admin pages work before that if a session cookie exists, and a fresh sign-in on
  `127.0.0.1` works by the form's own POST with no JS.

## Next

- Re-shoot the guide's Connect pictures (`TODO.md`).
- The owner tests PR #212.
