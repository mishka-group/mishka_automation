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
- An agent is a module with the behaviour `MishkaRunner.Agent`; each one in `agents/` says why its
  arguments and settings are there. A box is one with `MishkaRunner.Box`.
- `boxes/container.ex` is the container, `check.ex` and `check/` a round of checks.
- `priv/launch.sh` starts the agent in a process group of its own and ends the whole group.

## Try it

`cd runner && mix deps.get && mix ci`. The tests need `git` and no network: `test/support/bin` has
the programs that stand in for the agents and Docker, `test/support/stand_in_site.ex` for the site.

`MIX_ENV=prod mix release` makes the program; its command is `bin/mishka-runner`.

## Good to know

- The container has no network. Checks that need none run; an agent is refused until there is a way to the
  allowed hosts. The machine names its image in `MISHKA_RUNNER_IMAGE`, and nothing is pulled.
- `test/mishka_runner/real_container_test.exs` needs Docker. GitHub runs it (`CI` is set there); here it is
  `mix test --include container`.
- `--resume` finds a conversation only on the machine that had it, in the same task folder.
- Bare mode takes no subscription login: the machine needs `ANTHROPIC_API_KEY` in the environment of
  `mishka-runner run`.
- OpenCode 2.2.6 itself ran with the adapter's settings and arguments, against a stand-in model and a
  stand-in hub: a new conversation, the same one again, a tool of the hub, refused tools and a TERM. With the
  project's settings on, a repository's own permissions took the place of ours; so they are off.
- A real Claude Code or Codex was never started by it. The first time belongs to the stage that has the way
  out.
- Codex's own sandbox is off in the box: it can't start in a container, and it closes `.git`, where the
  agent has to commit.

## Next

- The site's side: handing out work and checks, and taking the reports. The runner asks and reports already.
- The proxy, with the allowed hosts of the work as the only way out of a box (`hosts` is read, not used).
