<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Push mode with a real model (#24, ADR 0073)

- `runner/test/rig/` is a machine to try the runner on: Docker with a Docker of its own inside. Its head says how to start
  it. No key is in it.
- OpenCode did two tasks of a site with a real model: a digest without a repository, and an issue up to a draft pull
  request, with a bare repository and a stand-in for GitHub's API.
- An agent that a runner started hands its commits in at `/submits/<token>` of the runner's door. Both sides share
  `test/fixtures/coding/door.json`. The site gives tasks to the runner from the version `@least_runner` (`Dispatch.Ready`) on.
- The door passes on who asks a model (`user-agent` and the header of a session): some gateways answer nobody else.
- `format`, `compile` and `test` are the checks of a task that names none. Credo and Dialyzer are `picked?`.
- The real programs Claude Code and Codex did the same two tasks with a stand-in model, and went on after a kill, a
  restart, a stop, a limit reached and a refused address.
- While the site is away the runner starts no agent, and one that ended meanwhile goes on in the same try once the
  site answers (`Session`, `ask_site/1`).
- An hour's cache of a prompt has a count of its own (`cache_write_hour`, `token.cache_write.1h`) for the page's cost.
  The limit counts each token at the dearest price there is, so it needed nothing.
- "New task" searches the repository in its connection, and its machine is picked after the agent. No
  `depends_on` on a field of cards: gervaz knows a parent's value only from a list.
- `docs/coding.md`, "A machine from nothing", was followed word by word on an empty Linux user.
- Not tried: Claude Code or Codex with a maker's model, and a real pull request.
