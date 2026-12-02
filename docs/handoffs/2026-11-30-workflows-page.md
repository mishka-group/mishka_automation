# 2026-11-30: the Workflows page (#28)

## Done (branch `feat/stage-0-ground-work`, all pushed)

- `Workflow` reads what a lane draws in its own read (`:lanes`, `:master_read`, loads in
  `MishkaAutomation.Workflow.Lanes.loads/0`): `shown_state` (#75 words), `latest_run`,
  `recent_runs` (20), `well_share`, `trigger`/`trigger_kind`, `step_count`, `actor_role`,
  `paused_at`; `per_state` for the Board (`Preparations.FirstOfEachState`). Workflow and Run
  broadcast in gervaz's realtime shape (`automation:workflow|run[:<site>]:created|updated|destroyed`).
- The page `/admin/dashboard/automation/workflows` (`Live.Admin.Dashboard.Workflows.Index`), a
  sidebar child of Automation. The table, its filters, bulk actions and both forms are gervaz
  (`Resources.Fragments.WorkflowAdmin`, `RunAdmin`); the design is two templates
  (`Templates.WorkflowLanes`, `WorkflowBoard`) and their parts (`WorkflowChrome`, `WorkflowParts`).
- Core (PR #167): `Ask` asks why (`reason:`), `UrlNames` (the page owns #28's short address),
  `Picked` (a bulk action's rows as records).

## Checks

- `mix ci` green (149 tests); 10 LiveView tests in `workflows_page_test.exs`.
- Used in the host (port 4010, DB `mishka_cms_automation_check`) as master on All sites: lanes,
  board, chips, filters in the address, bulk pause with Undo, new draft, Run now.

## Guessed

- No cost data exists: the Cost column is not drawn. Owner names are the user's address (core
  users have no name). Search covers name, project and trigger words, not the owner's address.
- "Lower the level" and "Move to a project" are page forms (no resource action takes many rows).
- Run now's input rows are the input shape's names; "Add a value" is not offered (gervaz key_map).

## Next

- [ ] The workflow page (#56) and the builder (#33): the name, level and builder links point at
      `/admin/dashboard/automation/workflows/:id`, which does not exist yet.
- [ ] The sidebar count of Workflows (`Sidebar.Counts`), and "<n> newer workflows" on page 2+.
- [ ] AshOban schedulers of `Wait`/`Run` fail in the host without a tenant (seen in its log).
