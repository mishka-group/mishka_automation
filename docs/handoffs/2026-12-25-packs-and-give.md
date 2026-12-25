<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The packs of code where there is no server runner (#340), and giving work from outside

- `Checks.PackDrawer.place/1` is the line that says where a pack of code runs, on its card and in its drawer. The
  drawers have the board's chips: how much is on, and the profile.
- A step's Checks tab says why the packs of code are not offered: no repository, or no server runner. Only a type
  of step that can have a place for code says it (`StepType.places?/1`).
- `CodingTask`'s `:give` refuses work from outside without a machine, for every caller (`Tasks.ForMachine` with
  `vouches: true`): no machine without a strict sandbox could take it from "any".
- `Coding.Parts.written/1` shows what is asked of a task, on its page and in the window that gives it away.
- A note an agent has for its lines (`MishkaAutomation.Hub.Connect`, `note: true`) stands in the pairing drawer too,
  at the step that starts the agent.
- The board says "Stop the job" on one button and "task" everywhere else. The page says "task" everywhere.
