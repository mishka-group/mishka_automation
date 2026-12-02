# 2026-12-02: workflow pages, Track C (One workflow, #56)

Branch `feat/wf-c-workflow`. Read `docs/agents/admin-pages.md` first; this file lists what Track C
added and what other tracks plug into.

## What the page is

| Piece | Where |
|---|---|
| The page | `MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Show` |
| Its one read, lane, banner words | `MishkaAutomationWeb.Workflow.Page` (`read/2`, `lane/1`, `banner/2`, `runs/5`, `version/3`) |
| How it draws (buttons, six banners, to-do, Run now window, publish/step/version drawers, lower window) | `MishkaAutomationWeb.Workflow.Parts` |
| Its own parts on `admin:page:parts` | `MishkaAutomation.Plugins.WorkflowPage` (started in `MishkaAutomation.Application`, "Track C") |
| Tabs (LiveComponents) | `MishkaAutomationWeb.Workflow.Tabs.{Overview, Runs, Versions, Trust, Settings}` |
| Workflow additions | `Resources.Fragments.WorkflowPage`: settings attributes, `:update_settings`, `:duplicate`, `:go_live`, `to_do`, `tried_in_sandbox`, `recent`, `run_counts`, `runs_by_day`, `step_numbers` |
| Version additions | `Resources.Fragments.VersionChanges`: `changes` (`Calculations.VersionChanges.diff/2`) |
| Level history | `MishkaAutomation.LevelChange`, written only as the listener of `:level_changed` (`MishkaAutomation.Signals`) |
| Forms | `MishkaAutomation.Workflow.SettingsForm`, `MishkaAutomation.Workflow.LowerForm` (gervaz forms on resources with no data layer) |
| To-do list | `MishkaAutomation.Workflow.ToDo`, plugin event `automation:workflow:to_do` |

## Contracts for the other tracks

| Track | Plug in |
|---|---|
| E (Triggers tab) | a `:tab` part of `automation.workflow` with `order: 40` and `key: "triggers"`; the tab is a LiveComponent given `record` and `context`; read with `assign_async`, draw blocks with `Panel.panel`; the page sends `retry: key` (a block's Try again) and `changed: true` (its workflow or runs changed) through `send_update/2` |
| F ("Save as a template") | a `:menu_item` part with `handle: {Mod, :fun}` (`fun(socket, params)` answers the socket; the page's `@workflow` is in `socket.assigns.workflow`); orders 20–80 are free |
| A (run table) | the Runs tab draws its own rows today (`Tabs.Runs`, eleven of one result, counts from `run_counts`). When A merges, swap the rows for A's gervaz table of `Run` with its `workflow_id` filter; keep the segmented control |
| D (cards) | the waiting banner reads the newest run's open `:decision` wait (`until`, `decision["prompt"]`) and links to `/automation/decisions?card=<wait id>` |
| H (settings) | the run limit: workflow (`max_run_seconds`) > site setting > config > built-in, 0 = none (`StartRun`) |

## Decisions taken here

- The workflow's settings are plain attributes on `Workflow` (not a guarded_struct map): the gervaz
  form binds to them and Ash validates them; card wait and "then" moved there from the draft's
  `metadata.cards` (only `answered_by` stays in the draft).
- The run limit is one value, `Workflow.max_run_seconds`: the builder still sets it beside the
  trigger (the draft carries `limits.max_run_seconds`, `:save_draft` and `StartDraft` move it onto
  the workflow, `Document.load` puts it back for the trigger part); the Settings tab saves it too.
- `:publish` stays unchecked (builder, code, the engine's tests); a person publishes from the page
  with `:go_live`, refused while a to-do item is open.
- Delete: at once without runs, else 90 days after archiving (`MayDelete`), by the typed name.
- Trust tab shows the level part only; budget, "Ask to go up" and its evidence texts, and the
  "Call a model" row (behind `Features.on?(:spend)`) are not drawn.
- Roll back asks why with `Ask` (`reason:`) rather than embedding the builder's RollBack form.

## Checks

- `MIX_TEST_PARTITION=_wfc mix ci` (with `HEX_HOME` set to an empty folder, see `FRICTION.md`).
  A copied `_build` keeps a stale dialyzer PLT that does not know the core's new admin modules:
  delete `_build/test/dialyxir_*deps-test.plt*` once.
- Chrome on port 4019 (`mishka_cms_automation_wfc`, master site moved to `wfc.localhost` so its
  cookie is apart from the other tracks'), as `master@example.com` and as `admin@site-a.test`:
  the draft with its to-do list, Try it with Add a value, the to-do and the lane moving live, the
  publish drawer and "Publish version 1", the waiting banner counting down, failing, paused,
  healthy and running states, Activity, Latest runs, the Runs tab and its results, Versions,
  Trust with Lower it (empty reason refused) and the history, Settings saved and the run limit
  stored, Delete with runs refused, Duplicate, not here, another site's workflow not here, 390 px.
  Console and server log clean. Screenshots `scratchpad/screens/wfc-*.jpg`.

## Not done, or open

- [ ] Steps 3–7, 9 and 10 of plan 3.7 landed as one commit: the tabs share the page, its parts and
      its drawers, so they did not split by file.
- [ ] Runs tab rows are this track's own until Track A merges (see above).
- [ ] A tab change while the Settings form holds changes does not ask first (the core's unsaved
      guard covers windows only). `# core:` an inline-form guard in `Windows`.
- [ ] The Owner fact and the settings' Owner say "someone" when the owner is a master: a master's
      user row is not read in the site's tenant (the same as Track 0's "Started by").
- [ ] "Answers its cards" shows a count, not avatars; the failing banner's detail is the run's
      error only (no journal lines yet).
- [ ] The publish drawer and `:go_live` are the page's; the builder's Publish still uses `:publish`.
