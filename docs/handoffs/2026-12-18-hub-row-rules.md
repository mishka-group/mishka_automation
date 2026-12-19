# Handoff: an MCP's and a key's rules are HubRule rows (2026-12-18)

#193's last code gap. Built on `fix/hub-key-window` (PR #212) at 958068bd, on the local branch
`gap/193` (worktree `../_auto_193`); the commits are cherry-picked onto the PR.

## Done

- **One table for every kept rule.** `HubRule` has `mcp_id` (`HubMcp`) and `client_id`
  (`HubClient`), both deleted with their row. The `rules` arrays of `HubMcp` and `HubClient` and
  their change `Changes.HubRowRules` are gone. Migration: `mix ash.codegen hub_row_rules_in_hub_rules`.
- **One memory.** `Rules.Kept` keeps every scope: nil, a site's id, `{:mcp, id}`, `{:key, id}`
  (`Kept.of_row/1`). The first read on a node still reads every scope at once; a change forgets
  its own scope only.
- **The door reads memory.** `HubMadeGroups.group/1` and the open index (`HubOpenIndex` no longer
  copies rules) take an MCP's rules from `Kept.of_row({:mcp, id})`; `Hub.Auth` a key's from
  `Kept.of_row({:key, id})`. A `tools/list` stays 5 queries and a `tools/call` 7, with or without
  rules (`hub_row_rules_test` "reads the row's rules from memory").
- **One write path.** `Rules.Row` reads the row as the person, then runs `ToolChange :rule` with
  `mcp_id` or `client_id` on the row's site: the same checks, an activity line with why, soft
  removal. `HubRuleChanged` refuses a row of another site, a removed MCP and a revoked key.
- **The Rules tab is the hub table.** `HubRowRule` has Edit, Take away (archives), and under
  Archived Restore and Delete permanently (`RowRules.act/4`, `permanent_destroy/3`).
- Test kit: `hub_key!/1` and `hub_mcp!/1` take `rules:` (added after the row is made).

## Open

- The Chrome check of an MCP's and a key's Rules tab (Edit, Archived, Restore, Delete
  permanently) as a master and a site admin, once the branch runs on :4030.
- #193's stage 6 box (the design board picture on the issue) is not code.

## Gotchas

- A key's why for a rule change is on the `ToolChange` line now, not on `scope_why` (that stays
  for `:change_scope` of group, read only and calls a minute).
- `Hub.RuleForm`'s `target` is matched by a regex; a new target shape needs it widened, or the
  form refuses it with no visible error (FRICTION).
