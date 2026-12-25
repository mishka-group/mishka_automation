<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A level drops after its checks held (#362, #21)

A workflow whose checks keep holding its runs loses a level by itself, and a person can read why.

| Part | Where |
| --- | --- |
| The wait of a check says whose step it held | `MishkaAutomation.Wait :open`, argument `held_workflow_id`, signal `:check_held` |
| The rule: runs in a row, 3 unless the site says | `MishkaAutomation.Workflow.Trust.rule/1`, `drop_checks` |
| The drop | `MishkaAutomation.Resources.Actions.DropAfterChecks`, `Workflow :drop_for_checks` |
| Who is told | `MishkaAutomation.Trust.DropNotice`, `automation:level:dropped` |
| The runs, linked in the history | `evidence["held_runs"]` of the `LevelChange` |

## What counts

- A run a check held counts, whatever the person answered. A check with no answer holds a step too, so it counts.
- A run that succeeded with no hold starts the row again. Any other end counts for neither side.
- A finding marked as known holds nothing. A sandbox run never counts.
- A run that went on over a check finishes "with a warning", so it earns no level.

## Known limit

A step that waits because somebody is asked about the same already (`held/3` of a grader) opens no card of its
own, so that run doesn't count.

## Left

Levels and budgets of a bot belong to the bots (#38).
