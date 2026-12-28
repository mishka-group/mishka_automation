# Handoff: the assistant's box goes with the draft

2026-12-28. `docs/ai.md` ("The assistant of the workflow builder", "Its tab in the builder") is the guide.

- **Done**: with one workflow open in two tabs, the box is in the tab that holds the draft, at once and without a
  reload. `AI.Assistant.ask/4` and `ask_kept/2` refuse a page that does not hold it before anything is kept or a
  model is asked (`Builder.Door.holds/1`); the box, a try, "Ask it again" and the Audit's Fix all go through them.
- **Why it was wrong**: the builder tells the session why a page may not change the draft after that page was drawn, and
  the tab read it while it was drawn. So the tab that took the draft kept the old sentence, the one that lost it kept its
  box, and an ask from there was refused only when its change came.
- **How it is now**: `Assistant.Open.locked/1` reads what the page hands the tab: `editable?`, and the sentence in `locked`
  when the builder gives it. The released builder (0.0.6-alpha.2) gives none: the box is right with it too, and
  the sentence is the session's or a general one.
- **The page editor** has no holder: each tab of a page may change its draft. What locks it is Published, which both tabs
  read from their session; it was right, and a test keeps it.
- **The box, found by the same testers**: a starter is written after what stands in the box, also right after typing
  (`AskField.started_with/2`); a workflow has starters too; a message near 4,000 letters is counted and nothing is cut;
  the short head is for less than 640 pixels of height or a phone, so a laptop's window shows every part.
- **Files for agents**: `docs/ai.md`, `FRICTION.md`, `CHANGELOG.md` updated. `GLOSSARY.md`, `TODO.md` and
  `usage-rules.md` not needed: no new word, nothing left open, no host calls any of this.
- **Checks**: `builder/assistant_tab_test.exs` ("one workflow in two tabs of one person"),
  `builder/assistant_page_tab_test.exs` ("both tabs of one page may ask…", "on Published nothing is kept…").
- **Next**: nothing.
- **Questions for the owner**: none.
