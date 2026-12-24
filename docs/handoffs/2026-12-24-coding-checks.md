<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The site's checks (#24, #70)

What an agent hands in is checked on the site's server runner, and only that passes it. `docs/coding.md`,
"The checks", says how.

## Where things are

- `lib/mishka_automation/coding/checks.ex` holds the round: `hand_in/2`, `arrive/3`, `send_out/3`, `heard/2`,
  `run_again/2`. `checks/patch.ex` reads what came in, `checks/outcome.ex` decides, `checks/diff.ex` draws.
- `lib/mishka_automation/resources/coding_submit.ex` is one round. It is closed with its task and goes with it.
- `coding/check.ex` is the contract of one check; `checks/commands.ex` holds the five that ship.
- The page of a task is made of parts, `lib/mishka_automation/hooks/job_page.ex` (`automation.agents.job`):
  Changes is `web/coding/changes_tab.ex`, Checks `checks_tab.ex`, their words `checks_words.ex`.
- `test/mishka_automation_web/coding/checks_test.exs` goes the whole way over HTTP. The server runner is the
  test itself; the real one is tested in `runner/`.

## Good to know

- A task that passed stays `:checking` with the stage `:review`: nothing opens its pull request yet.
- A repository without Credo or Dialyzer has no result until its task names the checks it has.
- The site asks its code host once for the commit a task starts from.
- An installed site needs `mix ash.codegen` and a migration: the table of the rounds, and a task's
  `connection_id`.

## Next

- The step that opens the pull request of what passed.
- The first look with a real agent on a real repository.
