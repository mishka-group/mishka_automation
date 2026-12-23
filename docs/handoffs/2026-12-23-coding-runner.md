<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The runner of the coding agents (#24)

`runner/` is a program of its own: its own `mix.exs`, Req and nothing of the CMS. `MishkaRunner`'s
moduledoc has the map of its parts, `MishkaRunner.Session` what happens when something goes wrong.

## Where things are

- The shapes it shares with the site are the two files in `test/fixtures/coding/`, read by the tests of
  both sides. `runner/lib/mishka_runner/envelope.ex` checks work, `try.ex` makes the reports.
- An agent is a module with the behaviour `MishkaRunner.Agent`; `agents/claude_code.ex` says why each
  argument of Claude Code is there. A box is one with `MishkaRunner.Box`.
- `priv/launch.sh` starts the agent in a process group of its own and ends the whole group.

## Try it

`cd runner && mix deps.get && mix ci`. The tests need `git` and no network: `test/support/bin/claude`
stands in for Claude Code, `test/support/stand_in_site.ex` for the site.

`MIX_ENV=prod mix release` makes the program; its command is `bin/mishka-runner`.

## Good to know

- No box ships yet, so a machine says so when it is paired and refuses every task. The box comes with
  the check place.
- `--resume` finds a conversation only on the machine that had it, in the same task folder.
- Bare mode takes no subscription login: the machine needs `ANTHROPIC_API_KEY` in the environment of
  `mishka-runner run`.
- A real Claude Code was never started by it. The first time belongs to the stage that has a box.

## Next

- The site's side: handing out work and taking reports. The runner asks and reports already.
- A box, with the allowed hosts of the envelope as its only way out (`hosts` is read and not used yet).
- Adapters for Codex and OpenCode, each with a stand-in like `test/support/bin/claude`.
