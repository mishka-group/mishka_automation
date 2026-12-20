# 2026-12-20: Knowledge steps, fixes from the owner's Chrome test

The owner's tester ran the Knowledge steps on :4030 (site local-store, workflow "Refund answer
kwf"). What each finding turned out to be, and what changed:

- **Personal note titles on a site admin's Decisions (B5): not a bug.** The owner decided a site
  admin sees and answers everything a master sees on their own site. No change; FRICTION.md says so.
- **Keep a note in a read-only memory (B3).** The v2 run's effect failed after the run said Done
  ("This memory reads its pages where they are, so it keeps no notes."); the notes in General were
  the v1 runs'. Now "Keep it in" and "Knowledge it writes" offer only memories the person may keep
  notes in (`Builder.KnowledgeSetup.writable_choices/1`), the run fails the step with that reason,
  and the Audit shows `knowledge_write` (`MishkaAutomationWeb.Builder.KnowledgeAudit`, on
  `builder:audit:checks` by `Hooks.KnowledgeAuditChecks`).
- **Three runs, three notes (B1): by design.** The effect key is `<run>:<step>:<visit>`: a retry
  inside one run keeps one note, each run its own. The step's summary and `docs/knowledge.md` say so.
- **Approved note never read (B2).** The workflow reads only Site memory; Keep a note kept in the
  project's memory (General). The Audit's `knowledge_unread` warning names it. Also found:
  `Document.to_graph/1` dropped the draft's `knowledge` when the builder opened a workflow, so a
  later save lost it; it now rides in the graph's meta.
- **Sandbox Lua save (B4).** The script step hands `sandbox` to `Script.given/1`; `knowledge.save`
  answers `{ state = "recorded" }`, keeps nothing and logs a line.
- **Held note's Text tab.** It shows the note's text when there is no summary.
- **A step value at the caret (#250), fixed.** The Setup shows the earlier steps' values as chips under "+ Value from a step" (twelve, the window searches them all); a press puts `{{path}}` at the caret of the text setting last typed in, the first one's end when none was, through mishka_cms_builder's `PbSeoFields` hook (now also taking the field names its element lists in `data-seo-fields`, on PR #88), and the setting's own save keeps it, one History row. The window still writes at the end of the setting it names, for agents too.
- **A Lua `knowledge.search` at 16 MB (#251), fixed.** `Script.uncounted/1` sets the script's heap limit aside for the search, then collects and puts it back before the hits go into the VM. Measured in `script_search_memory_test.exs`: a cold search on a 3,072-dimension space failed under 3 MB in the script's process, and now runs in a 2 MB script. Running it in a task beside the script was tried first and dropped: a Test run's transaction lives in the script's process.
- **A Lua `knowledge.search` past the script's 1 s (#252), fixed.** A cold question waited 1,114 ms on the Gemini provider inside the script's clock. `Script.uncounted/2` now also stops the clock: the script process sends the waiting `Script.run/2` a paused and a resumed message, and the wait counts against every host call's 60 s share (`wait_ms`) instead; the step's log adds "knowledge.search waited N ms, outside the script's time limit." A busy loop still stops at its time. Proved by `script_test.exs` ("a host call's wait") and `knowledge/script_search_time_test.exs` (a stub embedder that takes 1.5 s, default 1 s limit), which failed before the fix with "ran past its limit of 1 s".
- **Checked on :4030:** Keep it in shows "Docs check (takes no notes)" for the saved choice and offers only writable memories; the Audit's `knowledge_write` and `knowledge_unread` show, then clear once Site memory is picked (the tester's v3 draft now keeps its notes in Site memory); a sandbox run's Lua save logs "recorded, not kept" and no note is made; a held note's Text tab shows its text.

Tests: `workflow_steps_test.exs`, `builder/knowledge_audit_test.exs`, `knowledge_note_page_test.exs`.
