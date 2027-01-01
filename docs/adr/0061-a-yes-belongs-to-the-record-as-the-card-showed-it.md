# 61. A yes belongs to the record as the card showed it

2026-12-24, for #186. A hub call that asks first says on its card every value a yes lets through,
each beside the one the record holds now. The person decides on what they see, and the call runs
later, when the agent looks again (`decision_status`). This says what the yes is good for.

Read before deciding: `Ash.Changeset.filter/2` (its condition is part of the `UPDATE` or the
`DELETE`, and answers `StaleRecord` when nothing matches), Ash AI's `Tool.Execution` (a change by a
query on the id, with no way to add a condition), and `after_transaction` hooks in core and here.

## The decision

1. **A yes holds for the record as shown.** With its sealed arguments the call keeps a mark of each
   field of the record (`Hub.Seen`), made from the record the card was written from. A mark cannot be
   read back. When the approved call runs, the record is read as the caller and compared. When a
   field differs nothing runs: the agent reads which fields changed (never their values), reads the
   record again and asks again.
   The record is compared at the press too: when it changed while the card waited, the yes answers
   nothing, the same card is drawn again with what changed and the values of now, and the person reads
   it again (`Resources.Changes.AsShown`, before the answer's own transaction). A card opened on the
   Decisions page is compared too, so it is drawn with the values of now before anyone answers. The card and the
   call's marks are written together, and an answer counts only for the drawing it was read on.
2. **The write takes the same record.** Between that look and the write another change may land, so
   the change itself carries the record's update time as its condition. When it is met, the record is
   looked at again, three times at most. So a call with marks runs through `Ash.update/2` or
   `Ash.destroy/2` here, not through Ash AI, with the same options, answer and error texts. The look
   and the write are not wrapped in one transaction: the `after_transaction` hooks of the actions
   would run before it ends.
3. **What moves by itself does not count.** When a trigger last fired or when a server was last
   checked says nothing of what the person decided. `Hub.Seen` lists such fields by resource, and an
   extension adds its own (`config :mishka_automation, :hub_moving, …`). A record that works by
   itself all the time, such as a run, is held to its name and to the fields the call writes.
4. **A tool of an outside server is held to its description.** What it changes is not known here, so
   the mark is of the tool's words and its input schema.
5. **A yes lasts a day, and works once.** `automation.cards.yes_lasts`, in hours, is a site's own
   (1, 4, 24 or 72 on the Settings page), counted from the answer. The first look claims the call.
6. **A card of a workflow keeps what it had** (ADR 0045): its step holds the values themselves, says
   them, and asks again when they are no longer the same.
   **One yes for one write** (2026-12-27). A workflow that asks before it saves met its tool's own "Ask
   first" right after, and asked the same person twice about the same values. So the card of an approval
   says each write after it under "This yes also lets through", in the words and with the mark of the
   write's own card, and its yes answers that card too (`Engine.CoveredWrites`). It holds for the next
   round of that step in that run, for the values and the record the card showed, and for a yes of a
   person who could answer the tool's own card. When any of it is not so, the step asks on its own card,
   which says what changed. As point 7 has it, the write is read whole only by somebody who could answer
   the write's own card and may open the record; every other read of the approval's card names the tool
   alone, and the yes of such a reader does not count for the write. The site's rule is met, not lifted:
   what the site keeps for a person or never allows, a risk class, a step's Guard and a line of the
   blocklist are never covered. Neither is a write the card did not list: one of a value made after the
   card, one behind a split, the sixth one, or one of a card older than this.
   At level 1 every step still asks, so a shipped template that asks a person before anything changes
   starts at level 2 and says so (`Template.StartLevel`). Its steps decide that, not a list of names: one
   that changes something first, asks nobody or takes silence for a yes starts at level 1, and so does a
   template a person saved.

7. **A card says to each reader what they may open** (2026-12-26). Its words are the record's, so
   whoever could answer it (`Decisions.Audience.hub_lock/1` is `:none`) reads all of it. Everyone
   else who reads the card, open or ended, learns that an agent's card waits, for whom, with which
   tool, what kind of record it is about and who answers. One preparation of `Wait` says so to
   every read that has a reader (`Resources.Preparations.Veiled`), from the lock the read loads with
   the card: no query more. A filter or a sort by those words finds only the cards read whole, and the
   hub answers no aggregate of them. The bell and the emails follow it: the person the card acts as,
   or was given to, reads its title and who asks, and whoever a permission reaches reads one that names
   no record and no agent.
   A workflow's card stays its run's, for whom its project lets read the run (ADR 0045). An ended
   card is what was asked and what was answered: it is never compared with the record again, and what changed
   since is told only while it is open (`Decisions.Card.since/1`). A card that asks to share a note
   follows the same preparation and lock, by its own rule (ADR 0099).
8. **A card is held to the rights its person had when it asked** (2026-12-26), whatever they are given
   or give up since. `Wait` keeps the names of those permissions in a column of its own
   (`acts_with`), not public and selected by no read, which the lock compares inside the database. A
   card older than the column is held to the rights of now, and is a master's when there are none.
   **When its person may use the hub no more** (`Hub.Auth.may_act?/3`: they left the site, are staff no
   more, or their account is gone), the open card ends by itself as `cancelled` with
   `"gone" => %{"person" => true}` and its call as `person_gone`, as their keys stop: a yes could run
   nothing, and nobody answers for somebody who left. No bell rings; the activity log has one line.
   The core's events of an account written or removed ask for it: one read by an index, and nothing
   more for a person whom no open card acts as.
   **When the key or sign-in that asked is revoked**, its open cards end the same way, with
   `"gone" => %{"key" => "revoked" | "ended" | "sign_in"}` and their calls as `client_gone`: only the
   client that asked fetches the answer (`Hub.Call.own/2`), never another key of the same person. A key
   that ran out may be given a new one, so its cards end once a person opens one or says yes. A machine
   that is unpaired and may be paired again only pauses its client, and its cards wait.
9. **What only its owner may read is shown on a card only to its owner, and only the owner says yes to
   it** (2026-12-27). An agent that keeps or changes a note in its person's own notebook asks that
   person: the call says so when it asks (`Knowledge.OwnCall`, `"own"` in the card's `decision`), and
   the lock is `:own` for everyone else who could answer it, whatever rights they hold, a master too.
   They read that an agent wants to keep or change a note in that person's own notebook, who asks and
   since when, and may only end it. The mark is of the moment the call asked; a note that became one
   person's own since is found by the lock, one that was shared since stays closed, and so does an older
   card of a Knowledge tool that said nothing. When in doubt, the card is its person's.
   While only the tool's own default would ask, a new note of their own is not asked about at all
   (`Hub.AloneWhen`, #381), and when a rule asks a person who cannot open Decisions, no card opens
   that nobody could answer: the agent is told so.
10. **A text with HTML is said in words, and nothing of it is hidden** (2026-12-27). The card says it
   without its tags, each link's and picture's address behind its words, and names the values it did
   that to; the text as it is written stays in the details (`Tools.PageText`). A text that holds
   anything words would not tell, such as a script, a style, a comment, a tag it does not know or one
   that never closes, is said as it is written, and so are two values that differ in their tags only.
   The record is named by its title. Its id stands in the details.

A call that makes a new record, and an action of its own, name no record of theirs, so they are held
to their arguments, their hours and the checks of the door, which all run again.

## What it costs

At the yes, the reads the card was made with. One read of the record when the approved call runs, and
one more for the write. The call's row keeps
one short mark a field, cleared when the call ends.
