# Handoff: the last Knowledge fixes from the owner's Chrome test (2026-12-20)

The plan is #228 (`docs/knowledge.md`). Everything here is on `master`; the gervaz part is on
mishka_gervaz PR #80 (`fix/fixed-filters-follow-url`), which :4030 runs through its sibling link.

## What changed

- **Space counters follow the pieces.** The embed batch writes `pieces` and `embedded` as two
  counts (the site's pieces, the space's vectors) instead of adding to them, so they can no
  longer drift (the live row read 171 pieces, 375 embedded). An index pass that drops pieces and
  an archive (`KnowledgeNoteItem.withdraw/1`) wake the embed job, so the counts follow an edit,
  an archive and a bring back. The live row was fixed by that path, not by hand: 217/217/217,
  then 216 after an archive. (`Knowledge.Embedding`, `Knowledge.Index.told/2`)
- **Typed model id.** Settings, Knowledge: typing narrows Model's list (it did already); an exact
  id the embedder knows (`ollama:nomic-embed-text`, not in the list) becomes the pick through the
  form's hook, and gervaz now takes a hook's value as a search select's pick, so it stays after a
  click away and See what it costs estimates it. (`EmbeddingForm.typed/2`, gervaz
  `Events.put_select_picks/2`)
- **PDF reading.** A parser may say it is not ready (`ready/0`); Settings, Knowledge has a
  "Reading files" part (each format Read or Off, and what to install). The PDF error names
  Poppler (`brew install poppler`, `apt install poppler-utils`); README "Tools on the server" and
  `docs/knowledge.md` say it. A PDF captured on :4030 is found by "quartz meadow falcon".
- **Same file name.** Capture, File: an upload named like a file in the media library says so
  and asks to pick it above or rename, instead of "could not be added".
- **Share Undo reopens the card.** Undo of an approval opens the same request and the same card
  again (`Wait :reopen_share`), so Decisions lists it under Waiting, not Answered.
- **localhost.** A link to `localhost` or `*.localhost` gets "The address points inside a private
  network."

## Tests

`knowledge/embedding_test.exs` (counts after edit, archive, bring back), `settings_knowledge_test.exs`
(typed id, click away, Reading files), `knowledge/parser/pdf_test.exs`,
`knowledge_capture_page_test.exs` (same name), `knowledge/share_test.exs`,
`knowledge_share_page_test.exs`, `knowledge/source/link_test.exs`, `knowledge/capture_test.exs`;
gervaz `search_select_field_test.exs`. Last run: 684 Knowledge, Settings and Decisions tests, and
2197 gervaz form tests.

## Checked on :4030 (master)

PDF capture and search, the same-name message, the counts after an edit and an archive, the note
page's "waits to be embedded" clearing with no reload, the typed `ollama:` id and its estimate
(cancelled, nothing started), share Approve then Undo (card back in Waiting, then taken back).
The server log had no error from our code. A site admin's view is covered by the tests only: the
shared browser stays signed in as the master.

## Open

- The host's Docker image has no `poppler-utils`, so a server built from it reads no PDF (it
  says so in Settings). TODO.md.
