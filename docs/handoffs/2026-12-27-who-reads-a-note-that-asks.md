# Handoff: who reads a note that asks to be shared

2026-12-27. ADR 0099 is the rule, `docs/knowledge.md` ("Who reads a note that asks") the table.

- **One place says it**: `Decisions.Audience.hub_lock/1` for a card of purpose `:share`, and `Preparations.Veiled` on
  every read of `Wait` with a reader. A new page that shows such a card needs no line of its own.
- **A new key of a share card's `decision`** is shown to whoever reads the card whole only, until it is added to the
  keys `Veiled` keeps for a share card. Add it there only when it can hold nothing of the note.
- **The title for anyone** is `Knowledge.ShareCard.title_for_anyone/1`, and `Decisions.Card.title_for_anyone/1` picks the
  right one for any card. A chat, a widget or a number that every reader shares says this one.
- **A note that asks by itself** goes through `KnowledgeNoteSave.open_for/3`. Pass `owner_asked: true` only for something
  the owner did by hand and was told of on the page (`Knowledge.Words.share_reads/0`); anything else leaves a
  person's own note with them and sends `Knowledge.KeptNotice` once.
- **A card whose owner has not asked** is their business alone: `Audience.unasked/0` keeps it out of `waits_for/3` and
  `waited_by/2`, so out of every deck but the owner's, and `Audience.open_cards/0` out of every number of waiting
  cards, the owner's too. A read of one card by its address starts from
  `Preparations.MayAnswer.by_address/0`, which finds it and says why it waits.
- **Beside a person's name** on People, and in their "Has to answer", stand only the cards they can answer or end
  (`Audience.acts_on/1`); the ones they can only read (`Audience.only_reads/1`) are a line under the list. The menu, the
  Overview, the Control room and the tile of People count the site's.
- **A request's title** is `note_title`, nil for whoever may not read it; `decidable` says whether the reader may decide now.
- **A host** needs `mix ash.codegen` and `mix ash.migrate` for `owner_asked`. Its default is false: a request about a
  person's own note is answerable once its owner asked by hand.
- Tests: `test/mishka_automation_web/share_card_reader_test.exs`, and share cards in the property test of the audience.
- **Checked by hand, voice notes** ([#316](https://github.com/mishka-group/mishka_automation/issues/316), closed): with a
  Whisper server of one's own (`base.en`) as the provider, a recording of 9 seconds was written out, a question found its
  words, and it cost 0. The job is `knowledge.transcribe`. With no model for it the recording is refused, and nothing
  stays in the media library.
