# 107. What was repaired becomes a lesson that waits, and says what it rests on

- Status: accepted
- Date: 2027-01-01
- Links: [#423](https://github.com/mishka-group/mishka_automation/issues/423), [#419](https://github.com/mishka-group/mishka_automation/issues/419), ADR 0067 (a lesson reaches every step in its scope), ADR 0100 (words from outside), ADR 0106 (lessons come to a coding agent with its task)

## Why

Only a person's words became lessons. Most mistakes are found by a check: an agent hands work in, the tests fail, it
mends the work, and the next agent makes the same mistake. Nothing was learned, though both the mistake and its repair
were there to read.

A lesson is also strong: every step and every agent in its reach reads it. So whoever could write one without a
person could steer all of them.

## The decision

**A model reads the repair and proposes.** The job `lesson_writer` is asked once for each check that failed in one round and
passed in a later one. It answers one of four: nothing, a new lesson, the same as one there is, or one that takes the place
of another. It has no tool, and everything it reads is fenced as data. It never sends work back.

**A person says yes.** No lesson is read by anything before a person approved it. This holds for every way a lesson is
written: the writer's, the night's, an agent's over the MCP hub and a run's, whatever the memory says of notes. An agent or a run
that changes the words of an approved lesson, or brings back one a person put away, makes it wait again.

**It says what it rests on** (`LessonEvidence`): the answers people refused and the checks that were repaired, each with its run
or task. The same mistake again adds to the lesson there is, and asks nobody. The finding of a repaired check names it too, so a
finding leads to its lesson and back. A person may write a lesson from any finding, in their own words.

**A run waits for none of it.** The checks of a run are looked at by a job of their own once the run is over
(`MishkaAutomation.Run :teach`), and only a run with a check has one. At most five checks of a run are read. A sandbox try,
a try of an example and a memory run teach nothing, and neither does a run that is a held-back example or starts as one:
what the suite is judged by must stay unknown. The run is offered as an open example instead, and a person decides.

**A mark stays.** Work that read words from outside the site marks what the lesson rests on, and nothing takes the
mark away, also not later work that read none. The card says so to whoever decides. The title of such a lesson holds
none of its words, as a title is told where a waiting text is not.

**Every question is kept** (`LessonReview`): what came of it and why, also when nobody was asked. So a site sees what it pays for.

**It has limits of its own:** 300 letters a lesson, $2 a month as shipped (a limit of the site, 0 switches it off) and
twenty questions a day for one workflow.

## What else was weighed

- **Lessons that start to hold by themselves** after some agreement. A stranger who makes the same mistake often enough
  would then write the site's rules.
- **No lesson from marked work.** Most issues come from outside, and the check that failed is the site's own. A person who
  sees the mark can tell a good lesson from a planted one.
- **The judge of the answer writes the lesson.** It would grade its own advice, and its model is a dear one.
- **The job `fast_cheap`.** Then nobody could see or limit what lessons cost. A site that set no model for the writer is
  answered by that job's model, so nothing has to be set up.
- **Waiting for a second repair** before a model is asked. One clear mistake is enough for a person to decide on. Without a
  model the second repair is waited for, as the check's own words are a poorer lesson.

## What follows

- The model of the lesson writer costs a little for each repaired check, within the month's limit.
- A lesson that takes the place of another marks that one old once it is approved, when it reaches as far. Undo brings it back.
- A site with no model at all gets lessons in the words of its checks.
- What an approved lesson says is the site's own word from then on. Its mark is on the lesson's page, not in the steps that read it.
