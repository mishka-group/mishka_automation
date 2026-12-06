# 2026-12-06: plugin contracts, layout by audience, permissions

Branches, not pushed and no PR yet:

- Automation `refactor/plugin-contracts` (see `git log master..HEAD`).
- guarded_struct `feat/plugin-contract`: the `callback` contract, `translate:`, `using:`.
- builder `fix/library-edge-scroll`.
- core `feat/builder-marks`: the optional `marks/2` callback of a builder kind's document.

Automation takes guarded_struct from its sibling checkout. Its CI stays red until guarded_struct
ships the contract.

## What changed

| Area | Now | Where |
|---|---|---|
| Plugin kinds | 11 kinds, each a guarded_struct contract (`use Kind, key:, label:`), one registry: `Plugins.all/fetch/infos(kind)`; a kind's core list goes through its installer event, so a plugin can add, replace or drop a core module by key | `plugins.ex`, `<kind>.ex` + `<kind>/<name>.ex` |
| Step types | the `:step_types` kind; `StepType` adds `use Jido.Action` through the contract's `using:` hook | `step_type.ex`, `step_type/` |
| Layout | Hook modules live in `hooks/`. One page's internals live in `<kind>/__page/`. Event names and page keys are in `Events`. Each section's modules live in its own folder (`settings/`, `engine/`). | GLOSSARY.md (Plugin, Hook) |
| Triggers | `fire`, `send_test` and `signal` are Trigger actions; `MishkaAutomation.Triggers` is gone | `resources/__actions/{fire,signal_triggers}.ex` |
| Public API | the domain's code interfaces, plus `signal/4`, `plugins/1`, `plugin/2`, `plugin_infos/1` | `lib/mishka_automation.ex` |
| Test kit | `Test.Case` for this suite and a plugin's, `Test.PluginCase` (`kind:`, `module:`), `Test.StepTypeCase`, `Test.Factory`, `Test.Engine` | `lib/mishka_automation/test/`, `docs/testing-plugins.md` |
| Dev seeds | `Dev.Generator` on `Ash.Generator`, every action argument named | `dev/` |
| Permissions | Every action a person can call passes three checks: the area (core `AccessPermissions`), the site (a master passes) and the project role (`ProjectRole`). This closed the actions that crossed sites or were open to anyone. | `resources/__checks/project_role.ex` |
| Transactions | a workflow's new project is made before the transaction; card counts run after commit | `resources/__changes/new_project.ex`, `resources/__notifiers/count_cards.ex` |
| Builder links | The builder lives in its own `live_session`, so every link into it loads the page; a live navigation was refused and logged a warning | `Routes.link_to/1`, `Routes.open_editor/2` |
| Builder library | a tile dragged out of the library scrolls the canvas only after 2 s held inside its edge; a trigger tile is pressed, and carried a little it says so on the canvas (`drag_tip`) | builder `assets/js/pb_graph.js`, `builder/trigger_part.ex` |

| Several starts | Plan #96, stages #97–#104 (ADR 0008). A workflow keeps a list of triggers; each start runs its own line and a `meet` pipe goes on in another line without waiting. Publish checks reads per start (`line_read`) and the site's `automation.groups.max_starts` (Settings › Limits). The builder adds, chooses and removes starts and marks where lines meet | `workflow/draft.ex`, `pipe_kind/meet.ex`, `builder/trigger_part.ex`, `builder/document.ex` |
| Held runs | A trigger fire over `max_parallel_runs` is `:held` and starts by itself, oldest first, when a run ends or within five minutes. "Run now" by hand is never held | `resources/__actions/{fire,release_held}.ex` |
| Step tries | The workflow's "When a step fails" fills every step that sets no tries when it is published | `Draft.definition/3` |

## Checked

- Full suite after the starts work: 1082 passed. Browser test on the local host: starts, meet mark, preview start, remove start, limits; problems found there were verified and fixed.
- Earlier full suite: 1013 passed. The page tests (104) and builder tests (74 Elixir, 534 JS) passed after the last fixes.
- Dev and test compile with `--warnings-as-errors`; format, credo and dialyzer pass.
- In the browser on a local host:
  - "Create your first workflow" made the draft and the project "General".
  - The editor opened, and the server log is clean.
  - A library tile held over the library does not scroll the canvas.

## Left

- Should "Run now" also wait its turn when the workflow's parallel runs are full? Today it never waits.
- `line_read` does not yet check text templates that mention `steps.X`; a meet has no Audit fix button.
- The library edge glow while dragging was not checked by hand yet (the test tools cannot hold a drag).
- Builder `documents_test.exs:101,116` fail since core stores the permission catalogue before the tests (use `named_permission!`).
- Should an extension's trigger type be allowed as a workflow's main trigger? Publishing refuses it today.
- Should `ProjectMember` reads be filtered by membership?
- Should the "Send a test" button be hidden for people below the runner role?
- Release guarded_struct with the contract, then push the branches and open the PRs.
