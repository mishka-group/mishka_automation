# 108. What an agent's ops leave together is judged before any of it lands

- Status: accepted
- Date: 2027-01-01
- Links: [#446](https://github.com/mishka-group/mishka_automation/issues/446), ADR 0053 (an outside agent and the assistant use the same tools)

## Why

`workflows.apply` judged each op alone. Every op of a call could be right and the draft still be half of a workflow: a
webhook start with no pipe out of it, an empty group beside the one that held the first step. A cheap model sent just
that for a plain wish. The workflow would have run, because the engine begins at the first step when nothing says where,
but the canvas showed a start that leads nowhere.

A sentence in the instructions did not prevent it: the skill said already that an empty group is there to be used.

## The decision

**`Builder.Whole` judges the draft all the ops of a call leave**, for the site's assistant and for every outside agent.

- What has one right answer is **mended** in the same undo step and told under `mended`: the start is joined to the one
  group nothing leads to, and a new group with no step that no pipe touches is left out.
- What is half of a part **refuses** the call: a pipe to a new group with no step, and a step one of whose own outcomes
  leads on while another leads nowhere. For such an outcome the agent sends a pipe, or names it in the step's `ends_on`.
- What only the agent can know **lands** with the Audit's finding: of two groups nothing leads to, which comes first.
- What is right and still worth saying is **left**: a step that reads a whole webhook call.

**Only what the call brought about.** A fault the draft had before is the Audit's, so a person who asks for a new name
never gets a pipe they did not ask for.

**What holds for drafts made by hand is the canvas's.** A start that stands alone is marked "Starts here" on the step a
run begins at, and the Audit's `start_alone` joins it with one press.

## What else was weighed

- **One tool that takes a whole plan.** It would be a second language beside the ops, and outside agents use the ops.
- **Refusing two groups nothing leads to.** A refused call lands nothing, so the model writes all its ops again. In a
  recorded answer the model saw the finding and sent the one pipe that was missing.
- **Refusing a start that stands alone.** A refusal costs a model call, and here there is only one right answer.
- **Guessing that an outcome may end the run.** Only the person knows what "nothing happens" should mean, and a label the
  model forgot looks the same as one it left out on purpose. So the step says it, `ends_on` is part of the draft, and a
  run that ends there has no warning. The Audit's `no_path` writes it with one press for a draft made by hand.
- **Making `start_alone` an error.** Workflows that run today could not be published any more.
- **Joining the start when a draft is opened.** A load that changes a draft moves its stamp.

## What follows

- A call that adds groups and no step keeps its empty groups, since the next call fills them.
- A group that is meant to stay empty is added in a call of its own.
- A new rule about the whole goes into `Builder.Whole` with a test that sends ops, and needs no word in a prompt.
