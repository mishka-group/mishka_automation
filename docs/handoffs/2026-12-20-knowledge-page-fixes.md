# Handoff: fixes to the Knowledge pages (2026-12-20)

Five checked bugs in stages #232–#234 of the plan #228, fixed on `master`, each with a test that
failed first.

## What changed

| Bug | Fix | Commit |
|---|---|---|
| Search found pieces of old or archived notes | `Knowledge.Search` reads only items that are `fresh` (filtered in SQL before ranking). `Knowledge.Index` locks the note row, and a job whose note is no longer fresh ends `gone` and deletes its pieces. It is idempotent and safe in a race (index_test orders the messages, no sleep). | `7cea4f13` (#232) |
| An archived note's Versions tab said 1 and listed nothing | `KnowledgeNoteVersion.note` reads through `KnowledgeNote :of_version`, a read the archive filter skips (AshArchival `exclude_read_actions`). Reader rules are the same. | `0e44d805` (#234) |
| A memory card's count of notes changed only after a reload | The memory table follows `KnowledgeNote` `changed` events (`also ... rows`), and `note_memories/1` names the cards to touch: one, or two for a move. | `28670ea7` (#233) |
| A second tab's save overwrote the first | The Edit form carries `opened_version`. `KnowledgeNoteSave` refuses with "This note changed since you opened it. Reload to see version N." and the form keeps what was typed. A filter on the update catches the race. | `91fb8154` (#234) |
| The edit toast said the text is cut again | The Note board's edit form has no text field, so no edit changes the text. The toast is now "Saved as version N." | `91fb8154` (#234) |

## Checked on :4030 (master, local-store)

- Search for an archived or old pricing note finds only the November note.
- A new note in Engineering showed "1 note" with no reload, and "no notes yet" after it was archived.
- With two tabs open at v2, tab B saved v3 and tab A was refused with the sentence. Tab A's
  title and "What changed" stayed filled in.
- The archived note's Versions tab lists v3, v2 and v1.
- No browser errors, and no Ash errors in the server log.
- The dev DB had two pieces left behind by old notes. Re-running each item's `:index` action
  (the app's own path, no SQL) ended them `gone`, and a second pass found none.
- The host needed `mix ash.codegen knowledge_captures_and_linked_records` plus `mix ash.migrate`
  for #237 and #239 before :4030 opened again (FRICTION.md).

## Open

- The speed bar of `search_bench_test.exs` (50 ms) still misses on a loaded Mac, before and
  after this change. It is read on CI (TODO.md, #232).
