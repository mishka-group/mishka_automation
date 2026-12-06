# Handoff: Templates (2026-12-07)

Plan #106, stages T1–T10 (#107–#116). Branch `feat/templates` in this repo, and `feat/kind-more-actions` in mishka_cms_core and mishka_cms_builder (T5 needs both). Nothing is pushed yet.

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

1. Owner review on :4030, then push and open the three PRs (core, builder, Automation) and merge in that order.
2. Release core, builder and guarded_struct so CI goes green for builder and Automation.
