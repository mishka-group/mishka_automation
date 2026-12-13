# Handoff: a built-in Messages step family (#189) (2026-12-13)

Branch `lane/msg` in the worktree `mishka_automation_msg`, on top of master. Not pushed; to be cherry-picked onto local master.

## Done

- `MishkaAutomation.StepFamily.Messages` (key `messages`, label "Messages", tone `:message`) is a core family of `"automation:step_families"`, listed after `actions` in `MishkaAutomation.Plugins`. Shelves are shown in the list's order and asked in reverse, so it is shown after Actions and claims `cms.send_email` and `cms.notify` before Actions takes every `:tool` step. `http`, `cms.tool_call`, `script.lua`, `approval` and `question` stay where they were.
- The tone `:message` is valid in `MishkaAutomation.StepFamily`; its look is the design's Channels shelf: Library tile `bg-[#eef1fb] text-[#3d55b8]` with the `chat` glyph (`Library.Page.shelf_tile/1`), builder `var(--pb-focus-cool-soft)` / `var(--pb-focus-cool)` (`Builder.Library`).
- A family's `summary` is its shelf's tooltip on the Library page (`data-testid="library-shelf-label"`).
- The Library, the builder palette and the One step type page ("Shelf: Messages") all read the families, so nothing else lists them. No saved workflow changes: a workflow stores only the step type key.
- A plugin that replaces `messages` (same key, its own module) or drops it leaves the steps to Actions, never to Engine. That already held through the reverse claim order; it is now tested with `test/support/hooks/step_families.ex` (`ProbeMessagesReplaced`, `ProbeMessagesDropped`, `Test.StepFamily.Notices`).
- Design kit: the Library board's Channels shelf is now Messages, after Core, with Send an email and Notify people next to the chat plugins' send steps (each keeps its plugin); 37 step types. Only kit sources are committed; `site/` was not rebuilt (it is already behind master's kit for #188).
- Docs: the Plugins table, the `StepFamily` and `Actions` moduledocs, `docs/testing-plugins.md` (claim order, replace or drop), GLOSSARY "Step family", the builder guide's Library paragraph.

## Not done here

- The `family:` option of `use StepType` that the issue's example shows belongs to #190, so `Messages.member?/1` claims by key only. Once #190 lands, add `member?(%{family: "messages"})`.
- The three places that ask the families (`Library.Page.step_types/1`, `Builder.Library.steps/1`, `StepType.Page.Record.shelf/1`) still each repeat the reverse-order `Enum.find`; #190's `StepFamily.claim/2` merges them.

## Open

- The builder guide's picture `images/library-actions.webp` still shows the two steps in Actions (TODO.md, Library).
- Chrome check as in #189 ("Chrome checks for Haiku") on `http://localhost:4030/admin/dashboard/automation/library`, as a master and as a site admin.
