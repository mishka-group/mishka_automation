# Handoff: Enter and refusals in the New MCP window, and a start that no longer crashes (2026-12-18)

Lane Z after the Haiku role and IDNA checks. Built on `fix/hub-key-window` (PR #212) at 116ed326,
on the local branch `gap/z` (worktree `../_auto_gap_z`); the commits are cherry-picked onto the PR.

## Done

- **Enter in a search box.** Each picker of the MCP form (Tools, Leave out, whole extensions and
  groups) marks its own `searching[<picker id>]` input while its box has the focus
  (`Templates.ToolsPick.search_mark/1`, `search_focus/1`, `search_blur/1`), and the form's events
  hold a save while any mark is "1". The New MCP and Edit windows draw the same form; the rules
  form (`Hub.RuleForm`) has one picker and the same guard. The key window and "Add to an MCP" on a
  person's page draw no ToolsPick: their pickers are gervaz search selects, where Enter picks.
- **Refusals at the picker's top.** The Tools and Leave out pickers draw their field's errors in a
  `role="alert"` box first (`tools-pick-errors`); `UIAdapter.field_wrapper/1` hides the stock copy
  under the picker. Read only's refusal stays on its switch: the switch is short, and a refused
  save scrolls to it. This is the extension's one-off look; the reusable part, a field type that
  tells gervaz's wrapper it draws its own errors, is a gervaz change still to make (TODO.md).
- **A start that fails another rule.** `StartRun.missing_type/2` answers nil for a problem that is
  not `step_type`; a draft says "Its draft has problems", a live version logs one warning and
  says "Its live version can no longer be read". `Actions.Fire` starts the run with
  `rollback_on_error?: false`, so a refused start keeps its failed signal and the `hear` job ends
  well.

## Open

- The browser check of the two window fixes (TODO.md, MCP hub).
- The seeded samples that fail `input_field` on the dev site (TODO.md, Runs).
- A gervaz callback for a field type that draws its own errors (TODO.md, MCP hub; issue to file).

## Gotchas

- A test of a browser's form post with two inputs of one name must post them in the form's order
  and decode with `Plug.Conn.Query.decode/1`: a map in `render_submit/2` cannot hold both
  (`hub_mcp_sections_form_test`, `marks_posted/2`).
- An action that fails inside `Ash.transact/2` rolls back the whole transaction unless it is run
  with `rollback_on_error?: false` (FRICTION).
- The worktree commits with the sibling lock in place, unstaged (FRICTION).
