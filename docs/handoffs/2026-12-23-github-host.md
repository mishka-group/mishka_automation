<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# GitHub as a code host (#24)

`MishkaAutomation.Coding.Hosts.GitHub` is the first `Coding.Host`. `docs/coding.md` says what it does.

## Where things are

- `lib/mishka_automation/coding/hosts/github/`: `api.ex` asks, `words.ex` says a failure in one sentence and
  makes a run's text safe to show there, `repository.ex` reads, `proposal.ex` opens a pull request,
  `token.ex` is the connection kind, `pull_request.ex` the step, `repository_picker.ex` its list.
- `MishkaAutomation.ConnectionKind` has three optional callbacks more: `check/2` (a kind's own "Test it"),
  `labels/0` and `setup_note/0` (the words of its settings). A kind without them is as before.
- `test/support/code_shelf.ex` answers as GitHub does, from its docs (REST version 2026-03-10).

## Good to know

- `propose/3` needs `tree`, the tree hash of the commit the checks ran on, and reads the pushed one itself.
  `issue` is optional: a number, or the address of an issue of the same repository.
- The host takes a branch's name as it is given and refuses one that is more than letters, digits, dots, underscores,
  dashes and slashes. Making the name is the task's part.
- The list of repositories is searched in the 500 pushed to last. One further back is found by its whole
  name, `owner/name`.
- Only commit statuses are read. A check that GitHub Actions reports as a check run is not among them.

## Next

- The first look at a real token, with the real check of the coding agents.
- The task that calls `work/3`, `commit/3` and `propose/3`.
