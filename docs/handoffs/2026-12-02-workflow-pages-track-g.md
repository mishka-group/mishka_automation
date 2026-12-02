# 2026-12-02: workflow pages, Track G (One step type, #63)

Branch `feat/wf-g-step-type`. Read `docs/agents/admin-pages.md` ("One step type and the link to
it") and the Track 0 handoff first; this file lists what Track G added and the contracts others
plug into.

## How to link to the page (Tracks B and C, and any extension)

| Use | Call |
|---|---|
| The address | `MishkaAutomationWeb.Routes.step_type_path(key)` (Track 0's, stable) |
| A tab | `MishkaCmsCoreWeb.Live.Admin.RecordPage.tab_path(Routes.step_type_path(key), %{}, "form")`; tabs `overview`, `form`, `used`, `hooks` |
| A step's type name as a link | `<MishkaAutomationWeb.StepType.Parts.type_link key={step.type} />` (`inner_block` for the words, `testid` for the test id; the key when empty) |

Any key opens: a key no plugin brings is a missing step type (rose banner, no buttons, "Cannot
publish" on its workflows), never an error. Only a key that cannot be a step type's (`NOPE`) is
"not here". Keep the trigger node out: it is not a step type.

Where it opens from today:

- the builder's Step tab: the type's name under the step's name (`step-rail-type`);
- One workflow's step drawer (Track C, `feat/wf-c-workflow-rebased`): already links with
  `Routes.step_type_path/1` (`step-drawer-type`);
- One run's step record (Track B, still building): use `Parts.type_link/1` on the step's type.

## What exists now

| Piece | Where |
|---|---|
| Page | `MishkaAutomationWeb.Live.Admin.Dashboard.Library.StepType`: head (risk / Missing / Turned off pill, key and shelf chips), the missing and off banners, four numbers in a `Panel`, tabs from `PageParts`, Try its form window, hook drawer |
| Record | `MishkaAutomation.StepType.Record.of(key, site_id)`: registry, risk (`risk/1`), shelf (first family), plugin (OTP app), fields, output code, the site's switch; `used_by` is put by the page |
| Numbers | `MishkaAutomation.StepType.Numbers`: `used_by/2` (one count on `Workflow :holding_step_type`), `read/2` (one `Ash.aggregate` over `StepRun`: today, median ms of the week, failed share of the week); telemetry `[:mishka_cms, :automation_step_type, :numbers]` |
| Form rows | `MishkaAutomation.StepType.Fields.rows(module)`: the builder's Setup keys with kind, needed, rule (range, choice, longest text, default) |
| Output | optional `output/0` on `MishkaAutomation.StepType` (a guarded_struct); `MishkaAutomation.StepType.Output.code/1`; Http, HealthCheck, Condition, Approval fill it |
| Contract test | `MishkaAutomation.Test.StepTypeCase` (`use …, module:, output:`) |
| Try its form | `MishkaAutomation.StepType.TryForm` (gervaz, no table): name, the type's `:key_map` (its `setup_keys/1` given the page's `site_id` and `actor`, so the HTTP step offers the site's connections), output name (`^[a-z][a-z0-9_]*$`), when it fails; `:check` builds the settings with the type's module and saves nothing |
| Off on a site | `MishkaAutomation.StepTypeSwitch` (site, key, off, reason, off_by; `turn_step_type_off/3`, `turn_step_type_on/2`, one row per key, the reason kept after "on"); telemetry `[:mishka_cms, :automation_step_type, :switched]` |
| Library and publish | `StepTypes.usable/1` (the builder's library), `StepTypes.off_keys/1`; `Changes.StepTypesOn` refuses any action that makes a version holding an off type |
| Used by | `Workflow.step_types` (draft and live) and `live_step_types`, kept by `Changes.PutStepTypes`, GIN index; read `:holding_step_type` (archived left out) — fragment `Fragments.WorkflowStepTypes` |
| Parts | `MishkaAutomation.Plugins.StepTypePage` on `admin:page:parts`, page `automation.step_type`: `:tab` overview 10, form 20, used 30, hooks 40; `:header_action` try 10, turn_off / turn_on 20 (library area), new_workflow 30; `:fact` rows join "What it is" |
| New workflow | "Use it in a new workflow" opens `/admin/dashboard/automation/workflows?new=1`, which opens the shared New workflow window |

## Edits outside Track G's own files

- `workflow.ex`: one `fragments:` line.
- `workflows/index.ex`: `?new=1` opens the New workflow window (`open_new/2`).
- `builder/library.ex`: `steps/1` reads `StepTypes.usable/1` for the workflow's site.
- `builder/step_rail.ex`: the type's name is `Parts.type_link/1`.
- `workflow_pages_test.exs` (Track 0's): the "not here" key is now `NOPE`; `nope` is a missing
  step type, as #63 asks.

## Checks

- `MIX_TEST_PARTITION=_wfg mix ci`; Track G's suites: `step_type_switch_test`,
  `step_type_numbers_test`, `step_type_output_test`, `step_type_page_test`, and the touched
  `workflow_pages_test`, `step_setup_test`, `workflows_page_test`.
- Chrome on port 4023 (`mishka_cms_automation_wfg`), as `admin@site-a.test` and the master:
  `http` (Overview, Its form, Used by, Hooks and the drawer), Try its form with a bad then a good
  output name (the toast, nothing saved), Turn it off (a reason is needed) → the builder's library
  drops the Actions shelf and Publish v2 is refused with the sentence → Turn it on; the builder's
  type name opens the page; `seo.titles` (missing, held by a draft), `nope.missing`, `NOPE` (not
  here), `approval`, Use it in a new workflow (the form opens), 390 px; the master on All sites sees
  no numbers. Console clean. Screenshots `scratchpad/screens/wfg-*.jpg`.

## Not done, or open

- [ ] The design has no "examples" or "recent runs" block on this page; the four numbers carry
      the runs. Another extension adds such a tab through `admin:page:parts` (the page test adds
      one).
- [ ] "Needs a connection" is not a row: a step type does not say it needs one (the HTTP step's
      connection is optional). Track I's connections may add it as a `:fact` part.
- [ ] "Its form" lists the HTTP step's Connection field without the site's names (the table reads
      no connections); "Try its form" offers them.
- [ ] As master on `127.0.0.1:4023` the socket fell back to long polling and presses did not reach
      the page on that host (the site picker did not apply either); the walk's presses were done as
      `admin@site-a.test` on `site-a.localhost:4023`. A host setting, not this page.
- [ ] "Comes from the plugin" and "Open its plugin" are plain text: One plugin (#74) is not built.
- [ ] "Use it in a new workflow" opens the shared form; the new draft does not hold a step of the
      type yet (the form has no field for it).
- [ ] The "Open the builder" link in "Check the form"'s toast is left out: the try names no
      workflow.
- [ ] Hooks: the drawer's "what it does" for a plugin is the first paragraph of its moduledoc.
- [ ] "Runs today" is not live (#63 says it counts up; the design review says nothing on it is
      live): it is read when the page opens.
- [ ] The library's "missing" step type in rose and a faded tile for an off one belong to the
      Library page (#35), not built.
