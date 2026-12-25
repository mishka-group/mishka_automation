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
- "Runs on" of a group (#33) is `Workflow.RunsOn`: `runs_on` on the group, filled into the steps by
  `Draft.definition/3` and taken out by `Draft.of/1`. Read a draft's steps through `RunsOn.steps/1` where it matters who
  does them. The `work` of an AI step has no default for that reason: empty means "nobody chose". `api` on a group means
  "nobody", said on purpose inside a group that says something.
- A Setup form stays open while it is typed in, so its `defaults` are old after the first change. Ask what it holds
  through `MishkaAutomationWeb.FormState` alone: a field sent empty was taken back.
