# Handoff: the workflow editor's windows ask, and small finds of its testers

2026-12-28.

- **Done**, on `lane/editor-windows` (works with builder 0.0.6-alpha.3 and core 0.0.11-alpha.4):
  - The windows of seven pages that dropped typed text ask "Discard your changes?" (`notify_dirty` on their Gervaz form):
    a checks suite's case, a place to capture from, a step type's "Try its form", a provider's job, a channel's "Test it",
    the hub's "Try it" of a tool, a project's people. `Test.Leaving.assert_close_asks/2` checks each.
  - A start removed takes the group with it that holds nothing else, its lines too, in one undo step
    (`TriggerPart.removal_ops`). The Audit names a start as the canvas does (`Draft.start_names/2`).
  - "Put a value where you type" and "Value from a step" offer `input.<name>` of each declared input (`Values.earlier/2`).
  - A step's Logs, the run line and a note's "Read by" name a run by its number (`Run.Words.number/1`).
  - A loop that fails the run at its cap says "then fails" on the canvas and in the Outline (`Document.pipe_label/1`).
- **Done**, on `lane/editor-windows-builder` (needs builder 0.0.6-alpha.4 and core 0.0.11-alpha.5, whose guard asks for the
  editor's own windows and for a question with a reason):
  - The forms of the rail's tabs open in the builder's window (`FormWindow.open/2`), so they ask as the others do.
  - Cancel of a roll back's note and of the Level drawer's Lower form, and another name in "Connect", ask first
    (`Windows.before_loss/3`).
- **Checks**: every test of `test/mishka_automation_web/builder` on both branches, the page tests of the seven windows, the near tests of
  `test/mishka_automation`, format, `credo --strict`, `mix mishka_automation.credence`. Not opened in a browser.
- **Files for agents**: `CHANGELOG.md` and `TODO.md` (two sentences of the builder) updated. `GLOSSARY.md`, `FRICTION.md`,
  `usage-rules.md` and an ADR are not needed.
- **Guessed**: nothing.
- **Next**: raise builder and core in `mix.lock`, then land `lane/editor-windows-builder`. Then in a browser: type in "+ Loop",
  "Publish" and "Try in the sandbox", press Escape; press Back twice over the question.
- **Known**: the role form of a project's people drops a picked role on its own "Close"; Back out of the editor over a
  window with typed text is held by no guard.
- **Questions for the owner**: none.
