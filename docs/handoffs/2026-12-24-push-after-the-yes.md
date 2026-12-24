<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# From a person's yes to the pull request (#40)

"Open a pull request" with the setting "Coding task" waits after the yes until the branch is pushed, and opens
the pull request for the tree the checks ran on (`docs/coding.md`, "From the yes to the pull request").

## Where things are

- `coding/opening.ex`: which task, the wait, the command, what the agent is told, the refusal.
- `coding/hosts/github/pull_request.ex`: the settings `task` and `hours`, the outcomes `late` and `stopped`.
- `resources/coding_task.ex`: `:open`, `:opened`, `:not_opened`, `:refuse`. `:free` leaves an `:opening` task alone.
- `hooks/coding_answered.ex`: a refused card stops the task.
- `web/coding/job_head.ex`: the strip of an `:opening` task, with the command.
- `test/mishka_automation/coding/scenarios/push_test.exs`: the whole way, and every way it can end.

## Good to know

- The wait has the task's id as its key, as the step that made the task had. That one is over by then.
- The step looks after two minutes, then after as long as it waited already, an hour at most.
- A run that failed for good while GitHub could not be reached leaves its task `:opening`: "Stop the job" ends it.
- The machine's own runner pushes nothing yet: that comes with push mode.
- No page of it was seen in a browser yet.
