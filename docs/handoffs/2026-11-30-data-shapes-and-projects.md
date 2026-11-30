# 2026-11-30: data shapes, step types, workflows and projects

## Done (branch `feat/stage-0-ground-work`, all pushed)

- `MishkaAutomation.Schema` (+ `Field`, `Option`): a shape an admin makes, saved as data,
  checked by guarded_struct; `Schema.cast/2` checks a value with `GuardedStruct.Validate.run/2`.
- `MishkaAutomation.StepType` and `StepTypes`: a step type is a Jido 3 Action plus a settings
  shape. The core six (`http`, `health_check`, `delay`, `condition`, `approval`, `question`) are a
  fixed list; an extension's come through `automation:step_types`.
- `MishkaAutomation.Workflow.Definition` (+ `Trigger`, `Step`, `Edge`, `Meta`, `Limits`): one
  guarded shape with the graph rules in its main validator; `dump/1` round-trips.
- `Workflow`, `Version`, `Project`, `ProjectMember`: site rows; draft, publish, restore, pause,
  archive, move, lower the level; roles viewer < runner < editor < publisher through
  `Resources.Checks.ProjectRole`. Code interfaces on the domain.
- `MishkaAutomation.Provision`: the install plugin creates the permission names.
- The style pass after the `mishka-code-design` review: `resources/__changes/` layout,
  guardedstruct inside resources, PubSub and `PluginHook`, telemetry, pattern matching.

## Checks

- `mix ci` green at every commit (the last of this task: 106 tests).

## Guessed

- Project roles read as "each includes the one before" (#10); bulk actions are code interfaces
  that take a list (Ash bulk), not separate actions.

## Next

- [ ] Workflow `inputs` and a question's form need the one form component that draws any
      `Schema` (#10): done when one component renders every field type and shows
      `Schema.cast/2` errors at their path.
- [ ] Master write twins and the derived page state (failing, waiting…) come with the Workflows
      page (#28).

## Questions for the owner

- None.
