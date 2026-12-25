<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# One case on another model, unsaved settings, a skill's versions side by side (#69, #65, #25)

| Part | Where |
| --- | --- |
| One case on another model | `MishkaAutomation.EvalSuite :ask` with `model` and `case_id`, `MishkaAutomation.Evals.OnModel.asking/3` |
| Its window, and what it gave | `MishkaAutomation.Evals.Page.CaseModelForm`, `MishkaAutomationWeb.Evals.CaseDrawer` ("On other models") |
| "Changes not saved" and Discard | `MishkaAutomationWeb.Evals.SuiteTabs.settings/1`, the page's `settings_round` and `settings_dirty?` |
| What the examples said of both versions | `MishkaAutomation.Skills.Page.pair/3`, `MishkaAutomationWeb.Library.SkillParts.changes/1` |
| The way from a prompt to its versions | `MishkaAutomationWeb.Routes.prompt_versions_path/2` |

## Gotchas

- A trial of one case is a run with `only` in `asked_for`, as one of a case in five is. Whatever reads a trial as a
  word on a model leaves those out already.
- Safety is only ever tried whole, so its cases have no such button.
- The settings form has a round of its own. The page's other windows count `form_round` up, which would draw the
  settings anew and lose what was typed.
