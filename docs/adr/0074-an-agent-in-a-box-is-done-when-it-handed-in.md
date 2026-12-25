<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# 74. An agent in a box is done when it handed in

2026-12-25, for #24. It goes on from ADR 0073.

Claude Code, Codex and OpenCode each say in their own lines that they are done, that something failed and what it
cost. The lines differ, change between versions, and an error in one is often tried again. A runner that decides by
them calls good work failed and lost work done.

## The decision

1. **Two facts decide**: the program ended with code 0, and `tasks.submit` was taken by the site, which the door
   sees. The lines are the log and decide nothing, but for one: the first line of an agent that says it runs
   without the hub, or with other permissions than it was given, ends the try.
2. **One reminder.** An agent that ends well without a hand-in is started once more in the same conversation and told
   to hand in. After that the try has failed.
3. **The machine names the model** when the task does not, with its address and the variable of its key
   (`MishkaRunner.Agent.Setting`). Nothing is guessed from the name of a maker.
4. **The agent may only read its settings.** What else is in its folder is removed before each start, but for its
   conversations, which each adapter names.
5. **The image is asked, not the machine**, which agents it has, their versions, and whether the way out works. An
   agent older than its adapter was written for does not start.

## Consequences

- A fourth agent is one module, and a site's prices and limits hold for it without a line of its own.
- An agent that cannot call the tools of an MCP server does not run in a box.
- The image has to be made again to get a newer agent. The example in `runner/priv/image` names each version.
