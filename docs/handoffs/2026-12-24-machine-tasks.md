<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A machine's tasks (#71)

"On it now", "Tasks it took" and the numbers of a machine's page are read from its tasks.

## Where things are

- `lib/mishka_automation/coding/machines/work.ex`: every number in one read, "On it now" in another.
- `lib/mishka_automation/resources/__fragments/coding_task_admin.ex` is the table, drawn by
  `web/templates/coding_machine_tasks.ex`.

## Good to know

- A task is on a machine when its agent has it or had it last (`on_machine?`), and on the server runner when
  it checked a round. The runner's "On it now" are the rounds that run, not what passed and waits.
- "Today" starts at midnight of the site's time zone, by the last call of the agent.

## Next

- "Steps here" and its number come with the steps an own agent does.
- "Restart the runner" waits for the runner that starts agents.
