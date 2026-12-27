# 99. Asking to share a note lets the people who decide read it

2026-12-27. A note that asks to reach wider waits on a card for a person who may share notes
(#235). Whoever decides has to know what they decide about, and a note may be one person's own.
This says who reads it, where and until when.

## The decision

**Asking to share a note lets the people who decide read it on its card, until they have decided.**

1. **Whoever may answer reads it on the card.** The person picked to decide, whoever holds the permission to
   share notes and a master read the note's title and text there, while the card waits, whatever they find in
   Knowledge. Not in a search, not on the note's page, and not after the answer: a note kept narrow is its
   owner's alone again, and an approved one is read where it was shared. Any other reader of the site's cards
   reads "A note asks to be shared with ...", no text and no button. A note that is gone cannot be
   approved: its card says so and can only be closed.
2. **One's own note asks by one's own hand.** A note of a project, a workflow or a run, and a lesson, is made to
   be reviewed, so it may ask by itself. A note that is one person's own may not: when an agent or a workflow of
   theirs wants it to go wider, no request is made, it stays theirs, also in a memory where an agent's notes wait, and the bell tells them once with the
   way to ask. Their press opens the card, and the page says before it: "The people who decide will read this
   note." The request keeps that they asked (`owner_asked`).
3. **An open card without that press opens the note to nobody.** Whoever decides reads that its owner has
   not asked, and has no button; nobody is reminded of it. It stands in no deck and in no number but its
   owner's, since nobody else can do anything with it; a link to it says why. When the owner asks, that request ends and a new one
   opens. Nothing is guessed for them, so no migration of the rows writes an answer in their name.

## How it is built

The rule is a part of the lock every read of a card loads already (`Decisions.Audience.hub_lock/1`, ADR 0061
point 7), in SQL: `:none`, or why not (`:not_yours`, `:owner_first`, `:gone`, `:kept`). `Resources.Preparations.Veiled`
leaves the words out by it, the answer's validation refuses by it, a filter and a sort by a card's words find
only the cards read whole, and the title and "may decide" of a request on the Knowledge page ask it too
(`Resources.Calculations.KnowledgeShareRead`). The note's text is never on the card: it is read for the person who
looks, with the lock in the same query (`Knowledge.ShareCard.with_note/2`). One door opens a request
that a note asks by itself, `KnowledgeNoteSave.open_for/3`, so the second point stands in one place.

## Considered

- **Ask the owner on a card of their own first.** A second card for a question the note's page answers with one
  press; the bell links to that press.
- **Tell an owner's ask from an agent's by who asked (`asked_through`).** It says who wrote the note, and an
  open request does not say whether its owner knew. A column that is false until they press does.
- **Show whoever decides the title alone.** Nobody can decide about a text from its title.

## What it costs

One boolean column. No query more on Decisions: the lock is one expression of the read. One read more when a person's own note
is held or kept narrow by an agent, to tell its owner once.
