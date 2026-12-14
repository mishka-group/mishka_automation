# Handoff: a site action is told in its own words, never its master twin's (2026-12-14)

Branch `summ` in the worktree `_wt_summ`, on master `01c23786`. Not pushed, not merged. Plan #197.
Needs the core's `feat/agent-actions` at `462317b9` or later as the sibling path dependency: its
`MishkaCmsCore.Test.AgentActionsCase` with `summaries: :required` fails on a map whose site action
has no `description` while its master twin has one (`borrowed` in `Actions.report/1`).

## Done

- `Removal :read` and `Workflow :read` carry a description of their own ("Reads this site's …").
  Each stays the primary read with the paging `defaults [:read]` gave it.
- The catalogue's stand-in sentence for a borrowed summary (`Hub.Catalog.site_summary/1`,
  `Hub.Tool.site_summary`, from `90fd8d3c`) is removed: every derived summary is now the site
  action's own, so `Tool.for_caller/2` no longer swaps it.
- The Library gap that read the twin's words is gone from `TODO.md`; the `FRICTION.md` row names
  the contract test that catches it now.

## Checks

`MIX_ENV=test MIX_TEST_PARTITION=_summ`: `hub/agent_actions_contract_test.exs` and every hub test
that reads the catalogue for a caller (17 files, 284 tests) pass. The new derived-tools test fails
on master's `Workflow :read`.

## Open

- A master reads the site action's sentence too ("Reads this site's workflows"), though a master's
  call runs the master twin (ADR 0027). The core's map gives one `summary` per tool; telling a
  master the twin's words would be a core change.
