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
  `test/fixtures/coding/door.json`. The site gives tasks to runner 0.3.0 and later.
- The door passes on who asks a model (`user-agent` and the header of a session): some gateways answer nobody else.
- `format`, `compile` and `test` are the checks of a task that names none. Credo and Dialyzer are `picked?`.
- Not tried: a real Claude Code or Codex with a maker's model, and a real pull request.
