# 59. The site decides, and a machine only works

2026-12-23. #24, #40, #70, #71.

## Why

Claude Code, Codex and OpenCode write code well and say "done" too early. A site that lets one near its
repositories has two problems: the CMS must never run a repository's commands, and nothing an agent or a
stranger's issue says may count as proof or as a yes. Several builders work on it at once, so what stands
between them is decided first.

## The decision

1. **The agent runs on a machine that is not the CMS**: a person's own, with their own sign-in, or a
   server that runs only the runner. The CMS starts no shell and holds no copy of a repository.
2. **Two ways to work, one task.** In *MCP mode* a person's own agent pulls a task through the hub. In
   *runner mode* the runner, a small program of its own, starts the agent on a paired machine.
3. **The machine always calls the site**, over HTTPS, and the site never calls a machine. No WebSocket: a
   call every few seconds goes through every proxy and needs nothing kept open.
4. **Two shapes pass between them.** `Coding.Envelope` is the work, signed with the site's key, for one
   machine, once, for a short time. `Coding.Report` is what the machine tells. The machine starts nothing
   that is not signed; the site believes nothing it is told about whether the work is right.
5. **The site makes the branch, runs the checks and opens the pull request.** An agent's word never passes
   a task. The machine pushes, with a credential the site never has, and the site compares the pushed tree
   with the one the checks ran on.
6. **Three kinds of plugin** (`MishkaAutomation.Plugins`): `:coding_agents`, `:coding_boxes` and
   `:coding_hosts`. A runner says which agents and boxes its machine has, and what no runner has is shown
   pale with what is missing.
7. **It is one plugin of Automation**, `mishka_automation_coding`, that a site may switch off, with three
   settings: the box of a new run, the fix rounds after a failed check, and how long a step waits for a
   machine.
8. **One live topic**, `automation:<site>:agents`, for the three pages (#76): what changed is the event's
   name, the record its data.

## Consequences

- A new agent, box or code host changes no page and no table.
- The site cannot stop a program on somebody's machine at once: it refuses the agent's next call, and a
  runner hears of the stop at its next one.
- What a machine reports as cost is its own claim, and a page says so.
- `Envelope`, `Report`, their JSON in `test/fixtures/coding/`, the callbacks, the routes and the topic are
  shared: whoever changes one tells the others first.
