# Handoff: Knowledge stages 4 and 5 (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This lane built the Knowledge page (#233) and
the page of one note (#234), each pushed to `master` when its tests passed.

## Stage 4, #233: the Knowledge page

- `MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Index` at `/admin/dashboard/automation/knowledge`.
  Its sections are `:panel` page parts of `automation.knowledge`
  (`MishkaAutomation.Hooks.KnowledgePage`, drawn by `MishkaAutomationWeb.Knowledge.Sections`),
  and a plugin on `"knowledge:sections"` hides or reorders them.
- Numbers (`MishkaAutomation.Knowledge.Numbers`, one aggregate each), memory cards and notes
  cards (gervaz tables on streams, realtime), scope rings, the trail of replaced notes, Find by
  meaning (`Knowledge.search/3`, caller `:page`), and "Read by runs today" (the run steps'
  searches of today, `KnowledgeSearch :runs_today`).
- Add a memory and Add a note are gervaz forms on the resources (`master_create`/`create`,
  `master_add`/`add`) with the site picker for a master. "How far it reaches" is the `reach`
  argument of `:add`, turned into the scope by the memory's kind.
- A site from before #230 gets its memories from `Knowledge.ensure_memories/1`: Automation's
  install and the seed's `knowledge` part (dev and prod).
- A note's life: `:make_old`, `:make_fresh`, `:archive` (with `why`), `:bring_back`, `:move`
  (`MishkaAutomation.Knowledge.NoteMove`, never to a wider memory), each a line of `history`.
- Test kit: `MishkaAutomation.Test.KnowledgePageCase`.

## Stage 5, #234: one note

- `MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Note` at
  `/admin/dashboard/automation/knowledge/notes/:id?tab=text|versions|runs|sharing`. Tabs and
  head buttons are parts of `automation.knowledge.note`; the buttons run
  `MishkaAutomationWeb.Knowledge.NoteActions` (Ask with Undo).
- Each tab reads its block when it opens (`MishkaAutomation.Knowledge.NotePage`). "Who can find
  it" asks the database through `Knowledge.Search.base/2` and `KnowledgeReach` over the note's
  pieces, never a second copy of the rule.
- Edit and Move are form-only resources, `MishkaAutomation.Knowledge.Page.NoteEditForm` and
  `NoteMoveForm` (declared in `Hooks.AgentActions` as forms over `:edit` and `:move`).
- A master with a site picked uses the tenant actions; the master twins need an account with no
  site and no tenant on the record (`Ash.Resource.put_metadata(record, :tenant, nil)`).

## Open

- Share requests (Ask to share it wider, Asking to be shared wider, Take it back): #235.
- Capture and Sources sections: #237, #238. Embeddings and "Model for embeddings": #236.
- Its pieces is a list read once, not a gervaz table: `KnowledgePiece` is being changed by the
  #236 lane (TODO.md).
- Used by runs shows only the reads the person may see: `KnowledgeRead`'s policy shows a read to
  a master, a holder of all of Automation and the person it was made for.

## Gotchas

- The test router reads the extension routes at compile time; a route added after it compiled
  needs `test/support/router.ex` recompiled (FRICTION.md).
- Words with placeholders carry bidi isolates: compare with `unmarked/1`, toasts by their text.
