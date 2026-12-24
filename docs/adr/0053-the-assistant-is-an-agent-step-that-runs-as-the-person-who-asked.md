# 53. The assistant is an Agent step that runs as the person who asked

2026-12-23. #323, #195, #19.

## Why

A person says what they want on the page of a workflow and its draft changes. That needs a model, tools
that change a draft, a budget, a log and a way to take it back. Automation has each of them already, for
the runs of workflows and for outside agents, with their tests and their limits. An assistant with a
loop, a permission check or an editor of its own would be a second copy of every one.

## The decision

1. **One message is one run with one Agent step** (`MishkaAutomation.AI.Assistant`,
   `MishkaAutomation.AI.StepType.Agent`), as the person who wrote it, in the project of the workflow it
   is about. The provider, the keys, the budget gate, the usage row and the log are those of every AI step.
2. **It changes the draft through the page of that person.** The builder keeps an ask on their session
   (`MishkaCmsBuilder.Assistant`), named by this run. `workflows.apply` in that run goes through it, by the
   forms and the checks an outside agent's goes through (ADR 0031), and needs no agents turned on. It
   ends with the answer, with the page, or when the person loses the right to edit.
3. **It is a sandbox run**, so no write of a tool runs in it, but for `workflows.apply` on that one draft
   while the answer works. It has five tools: read the graph, find step types, apply, check, and
   try the draft in the sandbox (once a message, and only when the person asks: #326).
4. **What it cannot do is not left to its instructions.** It has no tool to publish, start, connect or
   read a secret, and the builder refuses a raised level or limit from every agent.
5. **The site's stricter rule wins.** A site that keeps `workflows.apply` for a person, asks first or
   never allows it gets an answer that says so, and no model is asked.
6. **What changed is computed, never told by the model**: "changed" is written as each op lands
   (`Builder.Changed`), "still to do" is the Audit's. So is an answer with nothing to show: what was
   tried and why it was refused, and what the person may say next.
7. **How to build a workflow is a skill** (`building-a-workflow`), so a site may write its own, and what
   may be built is searched (`workflows.step_types`), so a step an extension adds is known at once.

## Consequences

- All one message changed is one undo step, also when it ends at a limit, is stopped or fails.
- Two people in one draft share the held session: an op on a part the other removed is refused, and
  nothing of that call lands.
- The talk is the document's: whoever may edit it reads the talk with its writers named, and may clear it.
- An outside agent has the same search and the same ops, so what makes the assistant better makes it
  better too.
- Each answer costs a hidden draft and a run, swept a day later as those of `MishkaAutomation.ask/1`.
- Rejected: a loop of its own in the page (a second budget, log and stop), and turning agents on for the
  person (it would open the draft to every agent with their key).
