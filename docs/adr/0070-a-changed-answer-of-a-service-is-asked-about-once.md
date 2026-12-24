# 70. A changed answer of a service is asked about once

2026-12-24. #345, beside ADR 0020 (a refused connection), ADR 0055 (what a workflow needs holds its
starts) and ADR 0065 (starts may wait for a refused connection).

## Why

A workflow reads a supplier's price list and writes the prices into the shop. One morning the supplier
names `price` `amount`. The address still answers 200, so nothing but the shape of its answer tells. The
check of a remembered good answer (`rule.answer_shape`) stops the run at that step. With 40 runs a morning
that would be 40 cards about one change.

## The decision

1. **A good answer is a shape**: the fields, their kinds, whether they are always there and may be empty.
   No value is kept, so a workflow holds nobody's data. It stands with the step's checks, so it is
   versioned and restored with the workflow.
2. **One card for a spell.** The first run that finds the change opens the spell (`AnswerChange`) and asks a
   person. Everything else of that workflow that needs the step waits: its starts in the queue that
   exists, its running runs at the step.
3. **It is a reason to wait** (`MishkaAutomation.WaitReason.Answer`), not a new queue and not a skip. A skipped
   start of an order is lost, and a wait has its limits already: how many starts may wait, for how
   long, and an archive that ends them (ADR 0058).
4. **The step declares it**, by the workflow, itself and the remembered answer. So another workflow of the same
   service has a card of its own, and a version with a newly remembered answer is not held by an old run.
5. **A yes is for the change the card showed**: the same fields, different in the same way, for the runs
   that were made before the yes. Any other change, and any later start, asks again. To accept a change
   for good, remember the new answer and publish.
   A no ends that run and asks nobody again about a read: what waits goes on by the next point.
6. **Only a read is tried by itself**, every 15 minutes, as a refused connection is. An answer as before ends
   the spell. No answer (429, 5xx, a time limit) says nothing. A step that changes something waits for its
   card or for a new version.
7. **Nothing is repaired without a person.** The engine tells what changed; it maps no field.

## The cost

A workflow with no remembered answer makes the queries it made before. One with it makes one more at a
start and one before that step. A found change makes two more and a write.

## Not chosen

- **Skipping after three changed answers**, as the issue first said: three cards, then lost starts.
- **Keeping the answers themselves**, five of them, as examples: more to look at, and a copy of a customer's
  data in a workflow anyone who edits it may read.
- **A yes that also lets later starts through**: prices would be written from a changed answer for weeks after
  one press.
