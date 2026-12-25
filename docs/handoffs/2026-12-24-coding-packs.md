<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The packs "Elixir" and "JS and TypeScript" (#340)

A Coding agent step on a repository takes packs of checks that run on the site's server runner
(`docs/coding.md`, "A step uses a pack").

## Where things are

- `coding/pack/{elixir,js}.ex` are the packs. A coding check names its pack and its profiles itself
  (`Coding.Check`), and `Evals.Packs` reads them beside the checks of a step, with `runs: :place`. `placed/2`
  gives the keys a step asks the runner for; `expand/2` leaves them out.
- A step type says with `place?/1` whether a step has a place for code, and with `place_checks/2` what was said
  there. `Engine.StepChecks` keeps that as rows of the run's checks. They stop nothing: the outcome of the step
  has it in it already.
- `coding/checks/found.ex` reads what a tool printed into file, line and sentence. `coding/checks/skips.ex` reads
  the change for lines that switch a check off (`skip?/2` of a check).
- `coding/checks/outcome.ex` decides: a linter whose every finding is known passes, a check that a new line
  switches off does not.

## Good to know

- The checks of JavaScript and Sobelow run when they are picked or in a pack. A task that names nothing gets
  the usual ones for Elixir.
- The JS checks need Node in the image of the server runner and `registry.npmjs.org` on the site's list of hosts.
- Only the tests of Elixir prove that a failing test came first.
- A task made by hand has no field for the folder and the limit, and leaves no findings.
- A test the change skips (`@tag :skip`, `it.skip`) is found by `coding/checks/skipped.ex`. It reads no line over
  300 bytes: some thousand open brackets on one line stop the node inside the JavaScript parser.
- The card of a pack of code on Checks and learning says where it runs, and links to Coding agents. No page of it
  was seen in a browser yet. The attribute `check_options` of a coding task needs a codegen on the
  host.
