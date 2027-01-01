# Handoff: one look for the assistant in both editors

2026-12-27. `docs/ai.md` ("Its tab in the builder") is the guide.

- **Done**: the Assistant tab of the page editor and of the workflow editor in one look (`Assistant.Head`,
  `Assistant.Talk`, `Assistant.AskField`), with revisions, Restore, starters in the page editor and "Advanced
  settings". The board Editor (`kit2/pages/Editor.page`) draws the same chat.
- **Why**: the design's pictures are the newer word; two looks of one assistant confuse. A message changes the draft at
  once, so the board's "Discard" and "Apply to the draft" are gone and Restore takes the change back.
- **The Audit's Fix**: `AI.Hooks.AssistantTab.take/3` is what the builder calls (`config.take`). It is a message like any
  other, so it holds the same rules, limits and costs.
- **With the released builder** (0.0.6-alpha.2) the chat has its whole look and nothing asks `take/3`: such a finding says
  "Show me", and the Audit and the agents' line look as before.
- **Decided**: the head folds into one row by the height of the window (`max-height: 760px`) or a phone's width, in CSS
  alone. Starters go once a talk began on such a screen.
- **A trap**: `[&_p]:m-0` on the tab beat every margin a sentence sets; it is `[:where(&)_p]:m-0`.
- **Files for agents**: `docs/ai.md`, `GLOSSARY.md` (Revision), `TODO.md`, `FRICTION.md`, `CHANGELOG.md` updated.
  `usage-rules.md` not needed: no host calls any of this.
- **Checks**: `ai/assistant_test.exs` ("a wish the editor hands on"), `builder/assistant_tab_test.exs`,
  `builder/assistant_page_tab_test.exs`; the board's `static` and `smoke`; in a browser at 1440, 1280 and 375 px, light
  and dark, with a real model.
- **Next**: [#398](https://github.com/mishka-group/mishka_automation/issues/398), a capture, a file and a model for one
  message. At the builder's release: its floor in `mix.exs`, and the line in `TODO.md`.
- **Questions for the owner**: none.
