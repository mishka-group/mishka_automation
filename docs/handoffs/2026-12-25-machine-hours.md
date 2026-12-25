<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A machine's hours, its wait and what comes then (#71), 2026-12-25

**Done**

- `Coding.Machines.Open` reads the three settings of a machine: when it opens on the clock of its site, how
  long a step waits for its task (`ends/3`), whether the model may take over (`model?/2`), and which waiting
  tasks have no open machine (`closed/2`).
- `Coding.Step.Job.stand/2` waits until that time. `AI.OwnAgent` lets the model answer only when the step's
  author and the machine both allow it.
- A step looks again when its task is freed, given or handed back, and when a machine's limits or pause change
  (`CodingTask :look_again`, an AshOban trigger; `Machines.LookAgain`).
- The run's page and the task's page say when the machine works again.

**Decided** (rows in `FRICTION.md`)

- Of several machines that may take a task, the most patient one counts.
- The time a machine is outside its hours is not held against the step.

**Open**

- `Coding.Tasks.room/2` still has its own copy of the hours. It moves to `Open.now?/2` once the work that also
  changes that file is on master.
- There is no setting for days of the week: the board has none.
