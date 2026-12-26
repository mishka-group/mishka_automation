# 92. A step goes on with every good answer of its own

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0006 (group rules compile to a made step), `docs/ai.md` ("A classify step's outcomes")

## Why

Inside a group each step went on with its type's first outcome. A Classify step's outcomes come from its settings: one
for each label, then `unsure`, then `refused`. Its type's first is `unsure`. So the next step of the group ran only when
the model was not sure, every label ended the run there, and with "May answer unsure" off no draft with a step
after it could be published.

A person who puts a step after a Classify step means: sort it, then do this. The step after reads which label it was.

## The decision

1. **A type with outcomes of its own (`c:MishkaAutomation.StepType.outcomes_of/1`) goes on with each good one.** It holds
   for the next step of its group, for the join of a group that runs side by side, for the parent of a group inside
   a group, and for the switches of the step, on or off (`MishkaAutomation.Workflow.Parts.goes_on/1`).
2. **`refused` and `error` stop,** as for any step: they go on by a pipe that names them.
3. **A label with a pipe of its own takes only that pipe.** An Otherwise pipe out of the group, and one with a
   condition, take each label no other pipe names. A loop out of such a group counts its rounds in one place.
4. **A type whose outcomes are the same for every step goes on with its first,** as before: an approval's `approved`, a
   condition's `true`.

## What it means for what is there

- A live version keeps the edges it was published with, so what runs today runs the same.
- A draft gets the new edges when it is tried or published. Where the live version lacks them, "Compare with live"
  and the Publish window name each ("After Sort it a run now goes on to Tell us on praise and question too").
- A group mode of an extension that hands no `ons` leaves on its `on` alone.
