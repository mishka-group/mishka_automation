# 79. A fix of a changed answer only reads it another way

2026-12-25. #358, on ADR 0070 (a changed answer is asked about once) and ADR 0053 (the assistant).

## Why

A supplier names `price` `amount`. One card tells it (ADR 0070), and the person who reads it may not know
which steps read `price`. The assistant of the builder can find and change them. But the names of the new
fields are words of an outside service, and "repair the workflow" said to a model may end in another address,
another receiver or a check taken off.

## The decision

1. **The press keeps a message** in the person's name, as "Describe it" does, and opens the builder, whose
   Assistant tab sends it. So a person sees each change land, has one Undo, and there is one assistant. The core
   names no AI module: `MishkaAutomation.Drafter` says whether somebody drafts.
2. **The message holds names and kinds, no value.** A field whose name does not look like a name is left out.
3. **What may change is compared, not trusted.** The draft before and after each op is read
   (`Builder.AnswerFix.Reads`): a path into the changed answer may name another field, and a step that only
   reads (Change the data, a Lua script) may be written anew. Everything else is refused, whatever the model
   says of it: an address, a receiver, a connection, a check, a look by a person, a start, a pipe.
4. **What is refused is listed apart** on the answer, in the words of the canvas, with a press that says yes to
   it. That is a message of its own, with the rights every message has.
5. **The try replays the run that asked**: its input, the changed answer, and what its other steps got from
   outside. Steps the sandbox can run itself run, since the fix may have changed them.
6. **The good answers stay.** The assistant does not decide what a good answer is. The tab says that the step
   still remembers the old one, since a published fix would stop at the check again.

## The cost

The Decisions page asks one query more for a card of a step's checks, and at most six for a card of a changed
answer. The builder asks one more when it opens: whether a message waits.

## Not chosen

- **Mapping the fields in the engine**, so a run goes on by itself: a guess would write wrong prices.
- **A yes on the card that publishes the fix**: the card asks about one run, and a publish is a person's, in the
  builder, past its gates.
- **Showing the model the answer**: it would send a customer's data to a provider for a rename.
