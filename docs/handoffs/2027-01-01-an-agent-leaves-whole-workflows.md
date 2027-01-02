# Handoff: What an agent builds is whole, and a start that stands alone is shown

2027-01-01, issue #446, its first two stages.

- **Done**:
  - `MishkaAutomation.Builder.Whole` judges the draft all the ops of one `workflows.apply` leave, for the assistant and for
    an agent outside (ADR 0108): it joins the start, leaves out a new group with no step, or refuses the call. The answer
    names what it put right under `mended` and what the person should hear under `left`.
  - `add_step` may leave its `group` out: it goes to the group of its `after`, or to the start's while no other group holds
    a step.
  - `Workflow.Draft.alone/1` says where a run begins when the start stands alone. The canvas marks that step "Starts here",
    and the Audit's `start_alone` has "Join them".
  - A step says on which of its own outcomes a run may end (`ends_on`): on its Guard, with the Audit's "It may end there",
    or by an agent. An agent's call that leaves such an outcome undecided is refused.
  - `Builder.Abilities` (#451) lists every form, canvas op and menu of the editor with the op or the tool an AI does the
    same with, or why only a person does it. `workflows.apply` has five more ops, and the assistant has `workflows.undo`
    and `workflows.rename`.
  - Fix in the Audit names its rule and every part. A tool the site keeps no longer stops the assistant when the draft can
    be changed without it, and a page loaded again goes on with the answer that works.
- **Rules to keep**:
  - Only what the call brought about counts. Every rule in `Whole` compares the draft before with the draft after, so a
    small change to an old draft is never refused for an old fault.
  - What is mended are ops in an agent's own words, made by `AgentOp` as the sent ones are. So undo, the places on the
    canvas and the words of the answer need nothing of their own.
  - A call that adds groups and no step keeps its empty groups: the next call fills them.
  - A new form of the editor gets its line in `Abilities`, or `abilities_test.exs` fails.
- **Files for agents**: `GLOSSARY.md`, `CHANGELOG.md`, `docs/ai.md` and guide 02 updated, ADR 0108 new. `TODO.md` not needed:
  what is left is in the issue.
- **Guessed**: that a start that stands alone is a warning and not an error, since such a workflow runs today.
- **Next**: what the assistant built shown as a short list under its answer, and a question with choices when a wish has
  two meanings.
- **Questions for the owner**: none.
