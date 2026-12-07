# Handoff: Templates (2026-12-07)

Plan #106, stages T1–T10 (#107–#116). Branch `feat/templates` in this repo, and `feat/kind-more-actions` in mishka_cms_core and mishka_cms_builder (T5 needs both). PRs: mishka-group/mishka_cms_core#173, mishka-group/mishka_cms_builder#50, mishka-group/mishka_automation#117; merge in that order.

## What a person can do now

| Stage | What works | Where |
|---|---|---|
| T1 #107 | A workflow made from a template takes the name given (blank or over 120 refused) | `resources/__changes/from_template.ex` |
| T2 #108 | Use opens a window: name, questions, usual cost, missing connections, then Create and open in the builder; Set up step by step keeps the 4-step wizard | `web/template/use_window.ex`, `template/__page/use_form.ex` |
| T3 #109 | Every template comes through `automation:templates`; saved ones through the installer plugin `Hooks.SavedTemplates` (ADR 0009) | `hooks/saved_templates.ex`, `template.ex` |
| T4 #110 | A saved template's card menu: Rename and describe, Update from its workflow, Remove | `web/template/parts.ex`, `resources/saved_template.ex` |
| T5 #111 | The builder's More menu: Save as a template (needs core `place: :more` + `shown`, builder draws it) | `web/builder/workflow_kind.ex`, `web/template/save_window.ex` |
| T6 #112 | Save form: who may use it (project, site, every site for a master), asks (connection, who answers), icon, tint, group | `resources/saved_template.ex`, `resources/__changes/save_template.ex` |
| T7 #113 | "Made from <template>" on One workflow and the builder's Workflow tab | `lib/mishka_automation_web/template/origin.ex` |
| T8 #114 | New workflow: From a template (searchable, paged picker); Workflows and Overview buttons | `resources/__fragments/workflow_admin.ex` |
| T9 #115 | A template may declare `usual_cost` | `template.ex` |
| T10 #116 | Browser test in Chrome: 23 checks pass; two bugs fixed (stale gallery is now live through PubSub and refuses a gone template; Overview counts workflows) | |

## Left out, on purpose

- Budget and language asks: no workflow budget and no AI step exist yet. Rooms of a team: no rooms concept.
- "It would have cost": runs record no cost yet.
- "Describe what you want": waits for the assistant stage.
- The builder's save toast has no "See it" link (gervaz toasts cannot open a new tab, and leaving loses edits).

## To know

- Host: the migration `automation_saved_template_scope` was generated and run in `../mishka_cms` (local only).
- A test run killed while `SavedTemplates` is stopped used to break the next boot; `test/test_helper.exs` switches Automation's stopped plugins back on first.
- The Overview's workflow count includes archived ones; it is read once, not live.
- The "no longer there" message on the gallery is a LiveView flash, while the page's other messages are gervaz toasts.

## Next

1. Owner review on :4030, then merge core#173, builder#50, automation#117 in that order.
2. Release core, builder and guarded_struct so CI goes green for builder and Automation.

## Later the same day (owner's second round)

- New workflow → From a template: the three newest templates sit under the search as cards (saved ones first), with "See every template" to the gallery; the search pages 15 at a time with Load more (`Pickers.recent_templates/2`).
- The builder's Audit follows runs live: a run that starts or ends answers `{:ok, overlay, :audit}` from `overlay/3` (core's kind contract), and the builder works the findings and insight cards out again. Needs core and builder `feat/kind-more-actions`.
- Run page: "Open the builder" beside "Open the workflow".
- A list or a group input is typed as JSON in Run now and the sandbox; the box's placeholder shows the shape (`Schema.input_rows/1`). Before, "Check a list of addresses" could never be tried, so never published.
- The one-click window hides "A few questions" for a template that asks none.
- Workflows, Runs and Templates filters are gervaz-drawn. Two gervaz gaps keep a small page `<form>` and the per-page `<select>`: mishka-group/mishka_gervaz#58.
- Rule added to the mishka-code-design skill: every admin form, table, filter and search box is gervaz.
- The builder's Audit sidebar is a mishka_gervaz table (`MishkaCmsBuilder.AuditFinding`, read in memory). A kind names its Audit's template and UI adapter with `audit do ... end`, and the Audit is mounted with them (gervaz mount props `template` and `ui_adapter`, mishka-group/mishka_gervaz#60). The workflow kind's adapter is `MishkaAutomationWeb.UIAdapter.Audit`, which falls back to the builder's Audit adapter and takes its `audit_*` pieces (gervaz `pieces`, mishka-group/mishka_gervaz#59). Both gervaz changes ride in gervaz's open PR, so builder and Automation need that gervaz release too.
