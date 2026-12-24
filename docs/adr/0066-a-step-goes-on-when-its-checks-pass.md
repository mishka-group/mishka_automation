# 66. A step goes on when its checks pass

2026-12-24, for #336. A suite proves a workflow before a publish (ADR 0051). Nothing read what a step made on a real run: a
dead link or a title of two lines reached the person who approves, or the site.

## The decision

- A step has a list of checks (`Workflow.Step.Check`): a grader of the evals (the same modules, the
  same `Verdict`), its options and what happens when it fails: `hold`, `ask` or `note`. There is no
  second shape for a result, and an extension's check runs in both places.
- They run right after the step made its output, before anything reads it
  (`Engine.StepChecks`), beside each other, each with its own time.
- No answer holds the step as a failure does, and is told as "unknown". A check that could not look is
  never counted as passed.
- A model's step that is safe to run again is asked to fix what was found, up to the site's "Fix
  rounds after a failed check"; the finding goes to the model as fenced data. Any other step, and the
  last round, ask a person ("Go on after ... though its checks did not pass?").
- On that card a person lets it go on, stops the run, or says "Try again": one more round with their
  words as the finding, for a step of a model that is safe to run again. It counts with every other time
  the run was sent back (`loops.default`), and after it a person is asked again.
- A yes to a step covers its fix rounds when they only ask the model again: the same step, the same
  input, what was found added. An agent with a tool that changes something asks for each, and the
  card says which round it is and what was found.
- A judge may ask or note, never hold: nobody measured yet how often it is right (#333).
- A sandbox run fixes as a live one and holds nothing.
- Light, Standard and Strict say how much of its packs a step uses (ADR 0069). A new step has none until
  a person picks.
- Every verdict is a row (`StepCheck`) of the attempt it read.

## What it costs

- A step without checks costs no query. One with them costs one insert for each reading.
- What the checks came to is in the run's data (`"checked"`), so a card says "2 checks passed" with no
  read.
- "Links resolve" opens addresses the way a step does: none inside the network, one redirect
  followed. A site that turns machines away passes with a note.
