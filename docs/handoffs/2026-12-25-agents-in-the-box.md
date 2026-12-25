<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# An agent in the runner's box (#24, ADR 0073 and 0074)

- The runner can start Claude Code, Codex and OpenCode in the container. The site sends no such work yet, so
  nothing of it is seen on a page.
- `MishkaRunner.Door.Route` is what the box asks (`/model`, `/hub`), `Door.Sums` what it cost, `Agent.Setting` which
  model the machine names. `Session` decides how a try ends.
- The hello has `programs` now: what the image holds, asked of a container once for each image. What is
  installed on the machine beside Docker counts for nothing.
- `test/mishka_runner/real_agents_test.exs` builds `runner/priv/image` and lets the three real programs do a small
  task with `StandInModel` as model and hub. It needs Linux with Docker and runs on GitHub. A newer agent: change
  its version in the Dockerfile and look at this test.
- Claude Code takes a text that begins with a slash as a command, also with `--disable-slash-commands`. Its adapter
  puts a line before it. Codex loads a skill that a word after a dollar sign names, so its adapter parts them.
- `GET /` of the door has to answer 403: the way out in the container waits for that.
- Not tried with a real model, and no agent's own number of dollars is compared with the door's.
