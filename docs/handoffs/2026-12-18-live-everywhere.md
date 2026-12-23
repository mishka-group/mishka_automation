# Handoff: live everywhere (2026-12-18)

TODO.md's "Live everywhere" lines (#76) for the Control room, Overview, One run, One workflow,
Workflows list, Templates, Decisions, Trust, Projects, Library, One step type, One tool and
Settings, plus the Library tool page's Calls today for a master on All sites (#188). Local branch
`todo/a` from `fix/hub-key-window` (PR #212), not pushed.

## Done

- `Topics`: `step_runs/1`, `step_type_switches/1`; `connections/1` takes `created` too.
- Control room follows connections, members, projects and step type switches; Overview and One
  workflow follow projects; One run follows workflows (its own, its parent's and its children's).
- Workflows list: `also MishkaAutomation.Project` (`WorkflowAdmin.renamed_project_rows/1`, one read
  of the renamed project's workflow ids) and the New form's choices read again on a workflow or a
  project change.
- One workflow › Settings: the core's `setting:updated|destroyed` for the site limits and card
  times (they are written through `MishkaCmsCore.Settings.put_as`, not `Settings.Store`, so
  `Store.topics` would miss them); "Last failures" reads again when the memory ring's counter
  (`Memory.Stats.failure_count/1`, one ETS lookup) moves with the second's numbers. No broadcast
  on the hot path.
- Templates: the setup panel reads its needs again on a connection change.
- Decisions: members (who may answer moves which cards a person sees). A card keeps the workflow
  name it was asked with (`decision.workflow_name`), so it does not follow workflows.
- Trust: a run that ends (an update that sets `finished_at`) draws its workflow's open requests
  again (one read of their ids) and the opened panel; a step run reads the month again, throttled
  like the head, and touches the rules whose pattern refused it.
- Projects: the open People drawer reads again on a member change of its project.
- Library and One step type: step type switches; Used by on a workflow that holds the type;
  Hooks on the installer's `:purge_create` of a step event.
- One tool: `Topics.block_rules`; `Use.numbers/3` takes `Hub.Numbers.scope/2`, so a master on All
  sites reads Calls today, Asked, Refused and the bars of every site (StepRun `:every_site`,
  HubCall `:master_numbers`, the same two queries). Used by and the calls list stay one site's.
- Settings: members, people, connections and workflows. A burst re-counts the menu once and tells
  the shown part `{:settings_moved, kinds}`: Roles, Chat channels and the Triggers kind tiles read
  again. The connection page's Used by follows workflows.

## Open

Nothing. Since 2026-12-23 Plugins, Pipeline and a plugin's page follow the installer's `"event"`
broadcasts (a hook started or stopped) and the site's workflows too (#76); a pipeline order not
saved yet keeps what the person moved (`Settings.Pipeline.redrafted/2`).

## Checks

Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files,
`ash.codegen --check` (no migration). 26 new tests, each red with `lib/` put back and green with
it; the touched test files pass (partition `_ta`).
