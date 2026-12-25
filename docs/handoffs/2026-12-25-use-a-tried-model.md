<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A tried model is put to use (#43, #69)

One rule for "Use it" on a suite's Models tab and "Use it where it passes" on Evals (ADR 0068, points 7 to 10).

| Part | Where |
| --- | --- |
| What it means for each suite, who may, why not | `MishkaAutomation.Evals.UseModel.parts/3`, `kept/1` |
| Doing it: live, in the draft, or the site's jobs | `UseModel.put/2` |
| Asking the owner, one card for one part and model | `UseModel.ask/2`, `MishkaAutomation.API.ask_person/1` |
| The owner's yes | `MishkaAutomation.Hooks.ModelAnswered` |
| The jobs a suite with no workflow asks | `c:MishkaAutomation.Evals.Subject.jobs/1` |
| The words of both pages | `MishkaAutomationWeb.Evals.Using` |

## Gotchas

- The model is judged by the newest whole trial of the same job; a trial of one case in five never counts.
- A yes on a card looks at the part again: a trial that fell meanwhile refuses it, and the card says so.
- A job also does the work of workflows that have no suite. The question counts the published ones that follow it.
