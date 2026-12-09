# 7. A decision card is its wait

Track D of the workflow pages plan (2026-12-02), for the Decisions page (#30).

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
