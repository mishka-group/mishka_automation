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
