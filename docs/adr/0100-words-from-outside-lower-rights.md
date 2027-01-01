# 100. Words from outside lower rights

- Status: accepted
- Date: 2027-01-01
- Links: [#387](https://github.com/mishka-group/mishka_automation/issues/387) and
  [#388](https://github.com/mishka-group/mishka_automation/issues/388), amends ADR 0023 (a rule only takes away:
  one more source that does)

## Why

A workflow, an agent or a bot is often there to read what somebody outside the site wrote: an issue, a comment,
a chat message, a form, an e-mail, a web page. Such a text may ask the reader to do something. A model that reads
it may do as it says, and no prompt and no detector changes that for certain: those published so far were passed
by people who took the time to adapt to them, and the makers of the models call the question open (the sources
are in #387).

So the guard is not about finding the bad text. It is about what a run may still do after it read **any** text
from outside, good or bad. And it has to hold for a workflow whose author never thought of it, so the engine
carries it and no step has to.

## The decision

Reading words from outside lowers what a run may do. Three rules:

1. **The engine marks them, and the mark follows them.** A start and a step type say where their words come from
   (`words`: `:ours`, `:outside` or `:passes`). What came through a door carries a mark: the door, the writer and
   the step that brought it. A step that reads a marked value hands the mark on with what it makes of it, through
   retries, groups, loops, another workflow, a signal and a resumed run. The author neither sets it nor clears it,
   and a plugin's step that says nothing hands it on.
2. **Fixed words run on, free text waits.** One thing ends a mark: a **typed answer**, a value the engine itself
   checked against what the step says it may be: a label out of a list, a yes or no, a number, a date. The worst a
   stranger can do with one is pick the wrong label. A sentence a model wrote after it read a stranger is the
   stranger's still. So a step that reaches outside or cannot be undone, filled with marked text, asks a person at
   every level; one that can be undone goes by the workflow's level as before.
3. **The run reads as whoever asked.** An agent with tools that read a stranger's words finds what a visitor of
   the site finds, whoever owns its workflow, and each tool of it that changes something or reaches outside asks.

This is the **floor**. It is one more reason to ask and never one to let: what a rule refuses stays refused, and
no rule, level or key lifts it. A person does, for one run, on the card: "I read it, go on" (a **vouch**).

The mark holds for a step's whole output, and for each typed field on its own: `steps.read.output.kind` may be
clean while `steps.read.output.summary` is not.

## Amended: where the words go

What a step asks for depends on where the words go, and not only on what its type says it changes:

- **An address.** Words that choose the host of a call ask, also of a call that only reads, since the address
  itself carries them out. With a host the site's people wrote, a call that reads runs and never leaves that host.
- **Another server's tool.** One that reads asks when it is handed such words.
- **People of this site.** A mail to them alone goes by the level. It shows which part came from outside, as text
  with no live link. A site may ask there too.
- **A coding agent.** It works in the strict sandbox once such words reach its task.
- **A trusted source.** A person who manages the site may say that a connection or a signed webhook speaks for the
  site. Its words then go by the level, except in a step that cannot be taken back or has a risk class, and a
  coding agent stays in its strict sandbox. No run, no agent and no key can say so.
- **Knowledge.** A note keeps whether its text came from outside, and brings the mark to each run that finds it.

## What else was weighed

- **A detector as the wall.** It is right most of the time, which is what a filter for noise needs and not what a
  wall needs. One may still be added as a plugin beside this, where it can only hold something back.
- **A fence and a careful prompt.** Kept: they make a wrong turn rarer. Nothing here relies on them.
- **A mark on each letter.** It would say which part of a sentence is whose. A model mixes what it read, so behind
  one the answer is unknown anyway, and every step type and plugin would have to keep it. A mark on the value is
  coarser and is never lost.
- **A step the author puts in front.** Forgotten once, it guards nothing.
- **Two models, one that plans and one that reads, with data carrying its rights through a program.** The typed
  answer is the part of it an admin can use without learning a language. The rest would be a second engine.
- **Stopping the run.** Then nobody could automate an inbox. Most of what such a run does is safe to do.

## What follows

- **A chat message is such a text, and its run reads for whoever wrote it** (ADR 0090): a guest as a visitor, a linked
  person in a private chat as themselves. Its answer in that chat is the one exception to the floor: inside the limits
  of ADR 0090 it goes out by itself, whatever door its words came through.
- **A bot's wake is a run like any other.** What a chat, a signal from outside or a workflow with such words gave it
  starts it with the mark, so its tools ask, and it reads what a visitor may unless a chat asked. Words of a
  trusted source that reach it through a signal or a team stay that source's. What it read from
  outside on its own way stays with its work and goes on with its answer to the workflow that waits for it.
- A workflow with no door in it behaves exactly as before, and no step costs a query more.
- The words an admin meets are in `GLOSSARY.md`; which test holds which part is in
  `docs/ai-security-review.md`, "Words from outside".
- A note of Knowledge keeps the mark. Other stored words that carry it on are a later step (#397).
