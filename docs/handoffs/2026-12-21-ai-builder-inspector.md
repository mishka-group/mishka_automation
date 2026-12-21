# Handoff: an AI step in the Builder (#266, first half, 2026-12-21)

The Step tab of `ai.generate`, `ai.extract`, `ai.classify`, `ai.compare` and `ai.agent`, the
Sandbox's "Run it for real", the Audit's lines and the Library's "How one step is put together".
The other half of #266 is the run's Cost tab, its Facts and the cost columns of Runs and Workflows
(`2026-12-21-run-costs.md`).
`docs/ai.md`, "The steps in the Builder", says how it works.

## Where things are

- `lib/mishka_automation/ai/builder/`: the forms (`prompt_setup.ex`, `tools_setup.ex`,
  `skills_setup.ex`, in the domain `MishkaAutomation.AI.Builder`), what they offer (`offers.ex`,
  `shelf.ex`) and the check of typed rows (`rows_fit.ex`).
- `lib/mishka_automation_web/ai/step_inspector.ex` and `ai/inspector/`: the chips and the field
  types; `ai/step_audit.ex`: the Audit's lines (`ai/hooks/audit.ex` adds them).
- `lib/mishka_automation/builder/setup_form.ex`: how any step type's own form saves.
- `lib/mishka_automation_web/builder/step_inspector.ex`: the contract of `inspector/0`.
- `lib/mishka_automation_web/library/anatomy.ex`: the Library's step.
- `workflow/sample.ex` `prompt`, `skills` and `models` read the steps' own settings
  (`Workflow.Page.ai_models/2`).

## Numbers

Prompt: five queries when it opens, none while typing; a comparison two more for each change of its
candidates. Skills: one query. Tools: at most one. Audit: none without an AI step, else five, two
more a comparison, up to two for the people agent steps name. Library: six. A workflow's page: two
for its models, none without an AI step.

## Left

- Hands-on checks in the browser, as a master and a site admin, and on a narrow screen: nothing
  here was looked at in one yet.
- The library's Tools and Skills tabs (#284); the Checks chip (#41); a prompt's Versions and tests
  (#43); My own agent and Server agent (#40, #71).
- Two field types are not only for AI and belong in gervaz one day: a label with a line at its
  right (the prompt's tokens), and a picker that searches and pages a list and asks one choice of
  each pick (`ai/inspector/picks.ex`).

## Host

No migration: the forms have no table.

## Gotchas

- A gervaz field type that draws its own label puts `data-role="automation-own-label"` on its
  root, and `UIAdapter.field_wrapper/1` hides the stock one.
- "Never" on a tool takes it off the step: the settings hold no such answer, and a tool that is
  not on the step is never offered.
- The page saves a change in a task, so a test that reads the saved draft renders and waits with
  `render_async/1` first.
