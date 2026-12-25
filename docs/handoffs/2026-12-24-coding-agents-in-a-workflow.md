<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Handoff: coding agents in a workflow (#40, 2026-12-24)

After [the runner](2026-12-23-coding-runner.md), [the checks](2026-12-24-coding-checks.md) and
[a machine's tasks](2026-12-24-machine-tasks.md). Decisions: ADR 0059 and ADR 0063. How it works:
[coding.md](../coding.md).

## What is built

- **The seam, the machines and the tasks**: the plugin kinds, pairing, and the tools `tasks.list`, `claim`,
  `context`, `progress`, `ask`, `release` and `submit` (`Coding`, `Coding.Machines`, `Coding.Tasks`).
- **A wait for work outside the run** (`Engine.Outside`): any extension's step type may ask for one.
- **The step "Coding agent"** (`Coding.Step.Session`, `Coding.Step.Job`): a task for a paired machine from a
  workflow, without a repository.
- **"My own agent" on an AI step** (`AI.OwnAgent`): Generate, Extract, Classify and Answer from notes.

## Decided on the way

- A machine's key starts with `mrun_` and is its own kind, not a hub key. Each machine has its own signing pair.
- An agent hands files in as text inside its call, and gets its inputs as named values: no download address.
- `tasks.ask` asks for a yes or for words. The first real agent asked which currency a list was in, and a card
  with only Approve and Reject sent it round in circles.
- A task that is late, failed or stopped ends its step on an outcome, which a pipe may follow. A run that ends
  there is finished, with `ended_on`, not failed.
- The site switch holds new starts only: a run that waits outside goes on when its answer comes. Time outside
  does not count against the run's time limit; the money limit is untouched.
- A task given back is ready for another machine, not for the one that gave it back, or its agent would take it
  again at once. A person's Free, Give or Run it again clears that.
- A task nobody can check (no server runner, a repository the site cannot reach) fails when it is handed in, also
  when the code host only did not answer at that moment: "Run it again" starts it on the same branch.
- The page's card shows the six tools of the design; `tasks.release` is named in the drawer of `tasks.claim`.
- The step has no "at most dollars": an agent a person starts reports no cost.
- A run another workflow started is as its parent was: from outside, its task waits for a strict sandbox.
- A machine with no owner is the site's, so its work counts for no person.
- An AI step's second ask is a second task, with the reason in its text.
- The answer's fields have no list of plain texts as a kind (`FRICTION.md`); an own agent's Extract has it, since
  it gives a JSON schema.

## How it was proven

- A stand-in agent that calls the hub's tools (`Test.StandInAgent`): `coding/step/session_test.exs`,
  `coding/scenarios/content_test.exs`, `ai/own_agent_test.exs`, `engine/outside_wait_test.exs`.
- A real OpenCode over MCP: a digest an editor sent back once, an import cleaned row by row, an error report one
  agent read and another wrote the patch for, Extract and Generate with "My own agent".
- Not with a real agent: two side by side, a workflow of its own for each item, a stop, a time that was up. Claude
  Code and Codex were not tried. The test of two claims at once shows the second refused; it does not prove the
  row lock under load.

## A host that updates

One `mix ash.codegen` and `mix ash.migrate`: columns on the waits and the coding tasks. Then a restart.

## Next

- A step that works on a repository, and the pull request after it (#24, #40).
- A runner starts agents by itself since 2026-12-25 ([tasks for runners](2026-12-25-tasks-for-runners.md)): "Send it to
  my machine" and "Server agent" can be picked once such a machine is ready.
