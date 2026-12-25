<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A step names a machine (#71, ADR 0063)

- `Coding.Machines.Named` holds the whole rule: what a step names, whether it may, and why its machine does not take its
  work. The save (`Validations.MachinePicker`, the builder's `Document.check/3`), the publish, the Audit and
  `Coding.Step.Job` ask it. Do not check a machine anywhere else.
- `Coding.Machines.Steps` is "Steps here", "Use the API model" and "Run it here again".
- `only_machine_id` of a task is the machine its step named. It stays when the task goes back to the list; `:give` and
  `:free` empty it. The host makes a migration for it.
- The stand-ins did every test. No real agent has done a step that names its machine yet.
- Next: "Runs on" of a group (#33): `Named.of/1` has to read the group a step is in too.
