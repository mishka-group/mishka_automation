# 7. A decision card is its wait

Track D of the workflow pages plan (2026-12-02), for the Decisions page (#30). Amended on
2026-12-11 (#134): point 5, a sandbox try's card is its starter's alone (see "Amendment").

## Why

The Decisions page needs a card per person's decision: its kind, title, who may answer, how it
was answered, reminders, who it was given to. The engine already keeps one row per decision, the
`Wait` of `kind: :decision`, which it locks, wakes on and expires (ADR 0004). A second table would
need to be kept in step with it in every one of those moves.

## The decision

1. **The card is the `Wait` row.** No second table. What the deck filters, sorts and counts on is a
   real column, added by the fragment `MishkaAutomation.Resources.Fragments.WaitCard`
   (`card_class`, `title`, `asked`, `answer_kind`, `reason_kind`, `answered_where`,
   `waited_seconds`, `then_text`, `remind_at`, `reminders_sent`, and who it was given to). The rest
   is the wait's `decision` map, shaped by the guarded_struct `MishkaAutomation.Decisions.Card`.
2. **A card is made when its wait opens**, from the run and the definition it follows
   (`Changes.PutCard`): its class, title, what happens next, the steps it may be sent back to, why
   it asks, its end time and its first reminder. A step type may say any of these itself in the
   decision it returns.
3. **Card classes are plugins** (`MishkaAutomation.CardClass`, event `automation:card_classes`).
   The core's are `ask`, `risk`, `out` and `pub`, picked from the effect of the steps after the
   card, `approval` for a card none of them claims, and `level` for a request to go up; an
   extension's classes are asked first, and a step type may name its card's class.
4. **The end time is the step's, else the workflow's, else the site's** (owner, 2026-12-02):
   `timeout_hours` on the step, `card_wait_hours` on the workflow (its Settings tab),
   `automation.cards.ends_after` in the site's settings, 24 hours unless set.
5. **The deck reads only the cards a person may answer.** The rule of
   `Validations.MayAnswer` is also a read filter (`Preparations.MayAnswer`), so the page never
   filters in Elixir.

## Consequences

- An answer is still the wait's `:answer`, so the engine's wake-up is unchanged; the fragment only
  records how it was answered.
- "Ask for changes" is not an answer the step takes: the run goes on at the chosen step through
  the engine's `resume_at` (Track X).
- Expired cards are the waits the `:expire` trigger ended; nothing else keeps them.

## Amendment (2026-12-11, #134)

The owner decided that the builder's "Try in the sandbox" asks how people's steps are answered: by
the first outcome (the default, the sandbox answers at once) or "Ask me". With "Ask me" the step
opens a real card, so it is still its wait and the run waits on it as a real run does. The card
keeps the starter's id in `sandbox_for` and names only them (`user:<id>`). Point 5 changes for such
a card: the deck (`Preparations.MayAnswer`) shows it to the starter alone, so a master or a site's
full Automation admin, who read every other card, do not read it, and `Validations.MayAnswer`
refuses anyone else's answer, a master included. A try is a person's own rehearsal: nobody else
should be asked, or able, to answer it.

## Amendment (2026-12-11, card words from the step)

An Approval or Question step says its card's words itself: besides its `prompt`, its Setup has an
optional title, "What it wants to do" (`subject`), a body and "Look at it" (`look_text`,
`look_code`). Each may hold `{{path}}` placeholders, filled from the run when the step opens its
card (`StepType.Human.decision/4`, with `StepType.Helpers.written/2` as notify, log and http fill
theirs), so an approver of any workflow reads what they approve. A word filled to nothing is left
out. Point 2 is unchanged in shape: `PutCard` still builds the card once; the step's words win
over the run input's `"card"`, which stays only for what no plain step can say (chips, evidence,
risk) until AI steps write them.

## Amendment (2026-12-14, a hub card acts as someone)

Point 5 still decides who reads a card. Answering an MCP hub card asks one more thing: the call
runs as the person it acts as (`decision.acts_as`), so someone else answers it only with at least
that person's reach and permissions (ADR 0021, amendment "who answers a hub card"). A site's admin
reads a master's card, read only, and cannot answer or give it.
