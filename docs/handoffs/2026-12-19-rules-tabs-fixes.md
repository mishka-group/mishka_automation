# Handoff: the MCP and key Rules tabs after the Chrome check (2026-12-19)

Fixes from `_owner_answers/check-193-rules-tabs.md` on top of PR #212 (`fix/hub-key-window`),
built on the local branch `fix/rules-tabs` (worktree `../_auto_fix_rules`), not pushed.

## Done

- **Archived rows say where they were.** Under Archived an MCP's rule says "This MCP" and a key's
  "This key" (`RuleCells.source/1`).
- **A too-long why on Take away stays.** Over 500 characters the question asks again with the text
  and "Why must be 500 characters or fewer" under it (`RowRules.remove/4`). Edit's "Why the change"
  already refused it inline.
- **The activity line names the MCP or the key.** `ToolChange` keeps `mcp_id` or `client_id` of a
  `:rule` line (no query more on the write: 7 before and after); the core's activity log reads the
  name in its one query and links to the row's Rules tab. Migration:
  `mix ash.codegen tool_change_rule_place`.
- **No Ash warning on `HubClient.revoke`.** An MCP removed or opened revokes its keys with
  `HubLeaveEditors.by_caller/0`; the MCP's change takes the agents off the editors after its commit.
- **The Library's source pick agrees with the header.** Its choices are the sources of the page's
  offered tools, handed in the form's defaults (`sources`).

## Open

- The Chrome check of these five on :4030, master and site admin, once the branch runs there.
- "Why this rule" on Edit is already editable (prefilled); see the lane report for the copy
  suggestion.

## Gotchas

- A `:revoke` run inside another action's transaction needs `HubLeaveEditors.by_caller/0` and the
  caller's `after_commit/1` (FRICTION 2026-12-19).
- The core's `Ask` closes its question before the page acts: a page that refuses the why reopens it
  with `typed` and `error` (FRICTION 2026-12-19).
