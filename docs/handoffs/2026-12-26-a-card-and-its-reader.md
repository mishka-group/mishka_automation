# Handoff: a card says to each reader what they may open

2026-12-26. ADR 0061 point 7 is the rule; the glossary has the word, **Veiled card**.

- **One place says it**: `Resources.Preparations.Veiled`, on every read of `Wait` that has a reader. A new read is
  under it without a line; one that only the engine runs is named in its `except` in `resources/wait.ex`.
- **A new key of a hub card's `decision`** is shown to whoever reads the card whole only, until it is added to
  `Veiled.kept/0`. Add it there only when it can hold nothing of the record.
- **A page that reads cards for someone who looks**, as another person or with no actor, hands the reader over:
  `Veiled.for_reader(query, reader)` before `for_read` (`People.Page` does). Numbers every reader shares
  (`People.Tiles`) use the title for anyone.
- **The title that names no record** is `Hub.Asked.title_for_anyone/1`, made of the card's own `decision`, so it is
  not stored and an older card has it too. Anything that tells of a card outside its pages, a chat for one, says this
  one to whoever a permission reaches.
- **The hub's tools**: `Hub.QueryFields` keeps the card's words out of `min`, `max` and `count` of a field, since an
  aggregate never passes a read. A filter and a sort do, so the preparation answers for them.
- **What changed since a card was asked** is `decision["since"]`, beside the body and not in it, and is drawn through
  `Decisions.Card.since/1`: while the card is open, and never on an ended one.
- **A press** is compared with the card as its reader reads it (`Press`, `as_read/2` of the Decisions page). The
  preparation gives both the same card, since both are read with the same reader.
- Tests: `test/mishka_automation_web/card_reader_test.exs`. The deck makes 14 queries with an open card and 7 on
  Answered, a run page 14, as before.
