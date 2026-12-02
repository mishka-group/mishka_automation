# 2026-12-02: workflow pages, Track F (Templates, #34)

Branch `feat/wf-f-templates`. Read `docs/agents/admin-pages.md` ("Templates and their setup") and
the Track 0 and C handoffs first; this file lists what Track F added and what others plug into.

## What exists now

| Piece | Where | Note |
|---|---|---|
| A template is a plugin | `MishkaAutomation.Template` (behaviour), `Plugins` kind `:templates` on `"automation:templates"`, contract `PluginCase.check!(:templates, …)` | `key label summary settings group source icon tint needs sample_input draft/1`, optional `setup_keys/1`; `settings/0` is the questions' guarded_struct (every field has a default) |
| The core's three | `Templates.Core`: `WatchSite` (schedule, health check, approval when not well), `CallAfterApproval` (by hand, approval, HTTP through the connection "The service"), `CheckAddresses` (for each address of the input, a health check; no question) | none needs a model; each builds and publishes (`core_templates_test`) |
| Saved templates | `MishkaAutomation.SavedTemplate` (`:save_from_workflow`, `:usable`, `:destroy`), `Changes.SaveTemplate` | one site's, or every site's (`site_id` nil, only a master); no Ash multitenancy, the read policy filters; the draft keeps no secret (`Engine.Lines.received/1` names what reads like one) |
| One list shape | `MishkaAutomation.Templates` (`list/1`, `fetch/2`, `filter/3`, `groups/1`, `answers/2`, `draft/2`, `needs/3`), `Templates.Entry` | keys: a module's, `saved.<id>`, `step.<type key>` (one step type, never listed); telemetry `[:mishka_cms, :automation_templates, :listed]` |
| Shared questions | `Templates.Questions` | `approver_key/1` (roles of the project, "Only me", the site's people), `put_approver/2`, `connections/1`, the page's sentences (`error/1`) |
| Made from a template | `Workflow :create_from_template` (fragment `WorkflowTemplate`, `Changes.FromTemplate`) | draft at level 1, answers in place, `template_key`; project: given, else named like the group, else the first the person may edit |
| The try | `template_try`, `:keep_template`, `:drop_template_try`; `Templates.Try` (`start/4`, `create/2`, `drop/2`, `steps/3`) | a sandbox run needs its workflow, so the try makes the draft first; "Create the workflow" keeps it; C's to-do then reads "Try it once in the sandbox" as done. Telemetry `[:mishka_cms, :automation_template, :tried \| :created]` |
| Health check from data | `StepTypes.HealthCheck` `url_from` (a dotted path of the step's data, `item.address`) | the only step type change |
| The page | `Dashboard.Templates.Index`, `MishkaAutomationWeb.Template.{Parts, Setup}`, `Templates.AnswersForm` (gervaz `:key_map` form, no table) | gallery in one `Panel.read`; setup is one LiveComponent; `cat q template step` in the address |
| Save as a template | `MishkaAutomation.Plugins.SaveTemplate` on `automation.workflow`: `:menu_item` `save_template` (50) and a `:banner` part that is the window (`Template.SaveWindow`) | the gervaz form's `after_save` hook toasts and closes the window, so One workflow needed no change |
| Page parts | `automation.templates` `:header_action` (own: `start_empty` 20, `Plugins.TemplatesPage`), `:setup_step` (a block in the panel; `area` `pick`/`connect`/`fill`/`try`, `record` the `Entry`) | tested with a plugin in `templates_page_test` |

## Edits outside Track F's own files

- `workflow.ex`: one `fragments:` line. `plugins.ex`: the `:templates` kind. `plugin_case.ex`: `check!(:templates, …)`.
- `step_types/health_check.ex`: `url` optional when `url_from` is set.
- `step_type/actions.ex` (Track G): "Use it in a new workflow" opens `/automation/templates?template=step.<key>`, so the draft holds one step of the type (the owner's ask).
- `application.ex`, `mishka_automation.ex`: Track F blocks.

## Decisions taken here

- The gallery is not a gervaz table: the plugins' templates are not rows, so the page lists through `Templates.list/1` and draws its own cards (the plan allowed this).
- "Start empty" opens the shared New workflow form on the Workflows page (`?new=1`), as One step type does, instead of a second copy of that window here.
- The try's draft exists before "Create the workflow". Leaving it for another card drops it with its runs; closing the page leaves it as a normal draft (named after the template).
- "Connect {name}" opens Track I's New connection form with the name and the bearer kind; its toast says "{name} is connected." (no check is made: Track I has no "test it", so "The check passed" would not be true). Only a holder of the settings area sees Connect.
- A saved template asks only "who approves" (when its maker ticks it); its card says "Saved by you", the maker's email, or "Saved here" when the reader may not read the maker (a site admin reading a master's).

## Checks

- `MIX_TEST_PARTITION=_wff mix ci`. Suites: `templates_test`, `workflow_template_test`, `core_templates_test`, `plugin_contracts_test` (the three core templates), `templates_page_test`, `save_template_test`, `step_type_page_test`.
- Chrome on port 4022 (`mishka_cms_automation_wff`), master on `127.0.0.1:4022` and `admin@site-a.test` on `site-a.localhost:4022`: gallery and chips, a jump ahead refused ("Finish "Pick" first."), a wrong address refused under the question, the sandbox try turning its steps live (the check came back slow, so the approval was "answered by the sandbox"), Create, the violet box and toast, One workflow with the template's steps and the to-do 4 of 4, Save as a template (site, then every site as master) and "Saved here", Connect "The service" turning the row green live, the empty search, the site admin seeing the global template and not the other site's, no "Every site" for the site admin, a no-question template, 390 px. Console and server log clean; the walk's test token is in no log. Screenshots `scratchpad/screens/wff-*`.

## Not done, or open

- [ ] Projects: the host's dev seeds make none, so "Make a project first: a workflow belongs to one." is what a fresh site says; the walk made two by hand.
- [ ] On a phone the setup panel sits under the gallery; choosing a card does not scroll to it.
- [ ] Cards are drawn from a list, not a stream (#34 says streams); the gallery is a few dozen cards at most.
- [ ] Engine/step-type, seen in ci: an HTTP step's header name becomes an atom when that atom already exists in the VM (the settings' dynamic field is read with existing atoms), and then the header check refuses it. Order-dependent; the call template carries no header because of it.
- [ ] A try draft left by closing the page is not swept.
- [ ] Hidden as AI: "Describe what you want" (both places), "Usual cost", "It would have cost", the `budget`, `language`, `scope`, `repos`, `limit` questions.
