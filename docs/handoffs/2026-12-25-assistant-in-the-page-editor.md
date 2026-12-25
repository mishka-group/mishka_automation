<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The assistant in the page editor (#327)

- It needs `mishka_cms_builder ~> 0.0.6-alpha.2` (its door for an extension: `MishkaCmsBuilder.Assistant`).
- What the assistant works on is a `Builder.Subject`: `Subject.Workflow` or `Subject.Section` (a page, a layout, an
  error page, a component). A third editor is a third module.
- A call of the assistant's run for a document goes through `Builder.AskedDocument`: as the person who asked, in the
  page they have open, while that answer works. "Agents on" of the document stays as it is, and an agent from
  outside still needs it.
- The words of what changed are `Builder.PageChanged`'s, read from the document and never from the model.
- One Undo takes back what one message made; the editor's own Undo does so too.

Tests: `scenarios/assistant_page_edit_test.exs`, `builder/assistant_page_tab_test.exs`. Docs: "In the page editor" in
`docs/ai.md`.

## Later the same day

- What was taken back is kept on the answer (`taken_back`), since the undo history goes with the page. The page that edits writes it, whoever pressed Undo or Redo.
- The answer of an apply names each new or moved element with what it is `in`, `after` and `before` (`PageChanged.placed/3`), and the person's line says the neighbour too. The index of `insert` and `move` counts blank text until the next mishka_cms_builder (TODO.md).
