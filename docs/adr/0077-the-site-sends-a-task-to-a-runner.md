<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# 75. The site sends a task to a runner

2026-12-25, for #24. It goes on from ADR 0059 and ADR 0072.

A runner can start an agent in a box. The site now gives it tasks.

## The decision

1. **The site claims a task for a machine that polls.** It is the claim an agent makes with `tasks.claim`, under
   the same lock, so one machine has a task. A machine that is not ready gets none: too old a runner, a box
   without a way out, a program that is missing or too old, no model, no key for it, no price, or a site without
   https outside of the computer it runs on.
2. **An attempt is one start of the agent.** The task goes out again as the next attempt while its machine holds
   it and nothing works on it: after checks that said no, after a person's answer, or when the work was lost on
   its way. Three starts in a row with nothing in between are the last.
3. **The agent has a token for one attempt of one task.** It is signed with the key of the machine, so nothing is
   kept of it. It opens `tasks.context`, `tasks.progress`, `tasks.ask`, `tasks.release` and `tasks.submit`, for
   that task alone, and ends with the attempt. Behind it stands one hub client for each machine, so a
   person sees what it called and can revoke it.
4. **The limit in dollars is the task's**, over all its attempts: its own one, or the setting of the site. What is
   left goes out with each attempt. The site prices the tokens again, and the higher of the two sums counts.
5. **What a runner tells is a claim.** `done` ends the attempt and nothing more. A task is done when `tasks.submit`
   took the work and the site's checks passed.
6. **`tasks.submit` answers what it did not take as an error**, with the reasons, for every agent. What it took,
   also "send the commits" and "the checks run", is an answer.
7. **The words of a task are not in the prompt.** The agent is told how to work and the id of its task, and reads
   the rest with `tasks.context`.


**The push.** The runner of the machine that did the work pushes, with the git login of that machine, since the site
has none that may write. The order comes after a person's yes, is signed, and names the round and the tree the checks
passed on. The owner of the machine names the repositories it may push to, none unless named, and the runner refuses
any other whatever the site signed. Work from outside is pushed by a person. The site believes the code host.

## Consequences

- A person needs to switch nothing on: a paired runner that is ready takes tasks.
- A machine that gets a new key ends the tokens of its agents.
- Work from outside goes to a strict box only, or to the machine a person named for it.
- Nothing is pushed by a runner yet: opening the pull request stays as it is.
