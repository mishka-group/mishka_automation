# 2026-12-01: Automation's parts of the workflow builder

Builder plan steps 18–25 (minus the engine) and G10, as plugins into mishka_cms_builder (#33).
Branch `feat/automation-builder`, cut from `feat/stage-0-ground-work` at `4bed8c5`; put it on top
of the engine work before a PR.

## Done

| Step | What | Where |
|---|---|---|
| 1 | The kind, its document, the route, the sidebar entry, the row action | `MishkaAutomationWeb.Builder.WorkflowKind`, `.Document`, `MishkaAutomation.Plugins.BuilderKind`, `.BuilderGroupKeys`, `Routes.routes(:admin_standalone)`, `SidebarMenu` (`automation.workflows.builder`) |
| 2 | Library in families (plugins on `automation:step_families`), node, group and pipe-label components | `MishkaAutomation.StepFamily`, `StepFamilies`, `Builder.Library`, `Builder.Nodes` |
| 3 | Forms with #33's errors: rename step/group, move, add a pipe, add a loop | `MishkaAutomation.Builder.Edits` (resources `Rename`, `MoveStep`, `AddPipe`), `Builder.FormWindow` |
| 4 | Step tab: Setup from the type's guarded_struct (`GuardedKeys`), Guard; saved as you type | `Builder.Typed`, `StepSetup`, `StepGuard`, `Builder.StepRail`, `Builder.Guard` |
| 5 | Group tab (G10): mode and rules from the plugins, inherited values, pipes and a loop's cap | `Builder.GroupSetup`, `Builder.GroupRail` |
| 6 | Publish tab and Versions drawer: real checks, publish, versions, roll back with a reason | `Builder.Publish`, `RollBack`, `Publishing`, `Builder.PublishRail` |
| 7 | Live: run dots, live link, run log, hide/show | `Builder.Live` (`topics/1`, `overlay/3`), `Builder.RunLog` |
| 8 | Logs chip, streamed | `Builder.StepLogs` |

How it fits together:

- `mishka_cms_builder` is an optional dependency (`mix.exs`). The route, the kind plugin and the
  row action exist only when `MishkaAutomation.Application.builder?/0`.
- Every form is a gervaz form over a resource with no table. Its action makes a graph op, and its
  `after_save` hook (`Edits.saved/2`) hands the record to the window, which applies the op through
  `DocumentSession.apply_op/3`, so `check/3`, undo and autosave see it. Typed forms apply ops in
  their `on_validate` hook (`Typed.changed/2`).
- Group keys: the builder names a new container `c<random>`; `BuilderGroupKeys` (on
  `builder:node:before_add_container`) gives it a key the draft accepts (`g_xxxxxxxx`).

## Builder changes (`mishka_cms_builder`, `feat/editor-kinds`, pushed as `c47f4e2`)

- `KindHost`: follows the document's `topics/1`, hands every unknown message to `overlay/3`
  (first `:opened`), `:toggle_overlay` flips `overlay.shown?`.
- `KindChrome`: rail tabs and windows get `current_user` and `overlay`; a `{m, f}` button label is
  called with `%{session, overlay}`; the library draws `section`s, `tile`s and an `svg` icon.
- `GraphCanvas`: node, container and edge-label components were read as `{:ok, mf}` and never
  drawn; fixed. Nodes get the overlay.
- Test kind `MishkaCmsBuilder.Test.LiveKind` and `kind_overlay_test.exs`.

## Checks

- `mix ci` green before each commit (`MIX_TEST_PARTITION=_builder`), 300+ tests.
- Chrome on the second host (`/Users/shahryar/Documents/Programming/Elixir/mishka_cms_builder_host`,
  port 4014, its `__extensions/mishka_cms_builder` points at the builder worktree
  `__extensions/mishka_cms_builder_auto`).

## Not done, or different from the design

- No Tools, Skills, Assistant, Checks profile, Prompt (AI) tab, level chip, version chip, Try in
  the sandbox, "Who has this draft open": nothing behind them exists yet.
- Toasts: a component's `put_flash` does not reach the builder page's flash group, so the forms'
  sentences are not shown (the change is). Needs a builder seam.
- The address uses the builder's `node` / `container`, not #33's `step` / `group`.
- The builder's chrome (library width 248, loop colour purple, the window box) is the builder's.
- The Triggers family has no step types (a trigger is not a step).
- Live dots and Logs could not be seen with real runs: the check database lacks the engine's new
  columns (`mishka_automation_runs.deadline_at`, `pieces_forgotten_at`; on `step_runs`
  `branch_id`, `checkpoint`, `closed_*`, `deadline_at`, `join*`, `rule_options`, `run_ms`, `slices`,
  `window`, `branches_*`; and the `mishka_automation_branches` table). Unit tests cover them.

## Next

- [ ] A builder seam for a kind's toasts, then show the forms' sentences.
- [ ] Rebase on the engine branch; migrate the check DB; see dots move in two windows.
- [ ] #33's remaining tabs once tools, skills and the assistant exist.
