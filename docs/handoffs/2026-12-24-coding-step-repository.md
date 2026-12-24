<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The step Coding agent works on a repository (#40)

A step of a workflow gives an agent a task on code, and the steps after it get `branch`, `tree`, `diff`,
`changes` and `evidence` (`docs/coding.md`, "A step of a workflow").

## Where things are

- `coding/step/session.ex` has the settings `connection`, `repository` and `checks`, and the output;
  `coding/step/job.ex` makes the task (`placed/2`) and hands on what the checks said (`checked/1`).
- `coding/checks/outcome.ex`: the task of a step is `:done` once its checks passed, and `:failed` when they did
  not after the last round or could not say. `:judge` tells the step.
- `coding/repository_picker.ex` with its handler is the list of repositories of any Setup form, read from the
  code host of the picked connection. `Coding.Repositories.connections/2` and `offered/2` list the connections.
- `test/support/stand_in_runner.ex` is the server runner of a workflow's test: `runner!/1`, `send_in!/3`,
  `check!/3`. `test/mishka_automation/coding/scenarios/repository_test.exs` has the whole way, to a pull request.

## Good to know

- One task of a step keeps its branch for good, so a loop goes on with it. Two steps side by side are two tasks.
- The step fails at once when the site has no server runner: its agent would work for nothing.
- `tree` is handed on only when every check passed on it. "Open a pull request" asks for it.
- Nothing is pushed by this step. The push comes after a person's yes (`2026-12-24-push-after-the-yes.md`).
- No page of it was seen in a browser yet.
