# 109. A group sends its run several ways at once by arrows, over the fan-out there is

- Status: accepted
- Date: 2027-01-01
- Links: [#453](https://github.com/mishka-group/mishka_automation/issues/453), ADR 0005 (branches are rows), ADR 0006 (what a failed branch does), ADR 0011 (a step after a together group reads its steps), ADR 0100 (words from outside)

## Why

A person who wants A to send to B and to C draws two arrows. Until now a run took one of them. What does run side by side
is a group set to "Together", and that is a box of single steps: a chain of several steps needs a box in the box,
and no arrow, condition or loop goes inside it.

## The decision

**An arrow kind, `split` ("At the same time").** Two or more of them out of one group are its ways. A way is the group its
arrow enters and every group only that way leads to. The first group that two or more ways lead to is where they meet.

**It compiles into the fan-out and the join there are.** After the group comes a made `fan_out` step with one branch for each way, and
before the meeting group a made `join`. The engine, its gate, its rows and its limits are the same, and no second way to run
things side by side came to be.

**The pair has a group key of its own**, `<group>__ways`. A fan-out finds its join by their group, and the group that splits may
be a "Together" or a "For each item" with a pair already. Whatever shows a group to a person reads that key as the
group (`Workflow.Parts.group_of/1`).

**Every way ends at the join**, also when the ways never meet. So the run ends once, after its last way, and a failed way is
handled in one place.

**The rules stand on the group the ways leave**, as `rules.ways`: when they are done, how many, what a failed way does, how
many run at once and how long they have. They are the rules a "Together" group has, with the same defaults. "When the
first is done" is a count of one, not a rule of its own.

**A failed way takes the failure arrow of the group that splits.** It has one already, and nobody has to draw a second.

**What cannot work is refused on the arrow, in a sentence**: one way alone, another arrow onwards beside the ways, two ways into the
same group, a second place to meet, an arrow into a way from outside, one out of it, and a split in a way.

**What may surprise is said at publish**: a later step that reads a way which may not have finished, and a step that cannot
be taken back in a way that may be stopped.

**A branch reads what stood before it in the branch it is in.** A "Together" group in a way is a branch in a branch, and its steps did
not see the earlier steps of the way. That was so in every nested group, and is mended for all of them.

## What else was weighed

- **Only the drawing:** two arrows make a "Together" group with an "In order" group in it for each way. No arrows,
  conditions or loops inside a way, and boxes in a box where a person drew two chains.
- **Ways that are truly apart**, each ending the run's part of its own. The engine then needs a run that is done
  and not done. "Carry on" gives what people ask for: a failed way does not stop the others.
- **A split in a way.** The engine could, the drawing could not say which join an arrow leads to. Refused for now ([#454](https://github.com/mishka-group/mishka_automation/issues/454)).

## What follows

- A draft without such an arrow compiles to what it did.
- Ways that were not waited for are skipped, as the branches of a "Together" group are: what they did stays done.
- Each way is a branch, and counts for the run's limit of branches and for "how many at once".
- Ways at the same time do not run in memory yet, like "Together".
