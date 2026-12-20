# Handoff: five fixes from the final Knowledge browser pass (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). The final browser pass found five things; each
has a test that failed first, and each was checked in the browser on :4030 as master and as a
site admin.

## What landed

- **Approving a note no project holds offers the asker's projects** (`Share.options/5`,
  `KnowledgeShareOpen.asker_projects/2`: one read of the project memories whose project counts the
  asker as a member). A project pick is a move to that memory through the `:reach` path that
  already existed; a memory of another site is refused (`share_test.exs`).
- **Edit the note has a Text field** (`NoteEditForm`, a gervaz `:textarea`). The text is read once
  when the window opens; a save with a changed text says "Its pieces are being cut again", and
  the index job cuts only what changed (by piece hash). Versions says "Text unchanged" for a
  version whose text equals the one before. The board has no Text field: FRICTION 2026-12-20.
- **A memory follows one address once**: identities `one_address` and `one_folder` on
  `KnowledgeSource`, live rows only (archived aside), with a migration; the form says "This
  memory already follows that address." The dev duplicate (elixir-lang atom.xml in General) was
  archived through Remove before the migration.
- **Find a note while no model for embeddings is on**: the title, the words-only line, no
  legend, and each score reads "match" with its meaning in the title.
- **"Model is required" after a pick** came from gervaz: a search select picked again emptied
  itself. Fixed at the root in mishka_gervaz#79 (branch `fix/search-select-pick-again`, the main
  checkout is left on it); `settings_knowledge_test.exs` shows the picked model, picked twice and
  posted with a stale empty value, reaches the estimate.

## Open

- mishka_gervaz#79 waits for review and merge; the host uses the sibling checkout until then.
