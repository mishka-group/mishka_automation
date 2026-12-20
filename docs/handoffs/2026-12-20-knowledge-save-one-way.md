# Handoff: one way for an agent to keep a note (2026-12-20)

The owner's Claude Code test on `/mcp/all` (a master, site local-store) asked to "save a new
note in Knowledge". The agent found the derived `automation:knowledge_note:add` before
`knowledge.save` and sent no memory. A person approved the card, the add failed with "Pick a
memory.", and the agent asked again with My notebook. That made two cards for one save. Fixed
in `09e2c314` on `master` (part of #240).

## What changed

- **One tool.** `AgentActions` skips `KnowledgeNote :add`, `:master_add` and
  `KnowledgeSource :add`, `:master_add`, each with its reason (`Actions.report/1`'s `skipped`).
  An agent finds only `knowledge.save` and `knowledge.add_source`.
- **A default memory.** An agent's note with no `memory_id` (`added_through: :agent`) goes to its
  person's notebook (`KnowledgeNoteSave.memory/2`). The answer names the memory:
  `memory_name`, a new aggregate of `KnowledgeNote`, loaded by the hub tool's new `loads`
  option (`Hub.Tool`, `Catalog`'s `@own`). The tool's summary says all of this.
- **Checked before the card.** `Hooks.KnowledgePrechecks`, on the core's `"agent:prechecks"`,
  builds the add with the call's input. It also reads the memory once. A memory of another
  site, a linked system's memory, no text, no title or a bad id is refused at once with the
  add's own sentence, and no card opens.
- **The call's site.** `Hub.Call` now hands prechecks the site the call acts on (a master's
  `site` option included), not the address's.
- **find_tools.** A query word under three letters matches only itself, so the `a` of "save a
  note" no longer matches every `automation` tool. "save a note" finds `knowledge.save` first.

## Checked

- Tests: `test/mishka_automation/hub`, `test/mishka_automation/knowledge` and
  `tool_page_test.exs` pass (1018). New cases are in `hub/knowledge_tools_test.exs`.
- By hand on :4030, with plain MCP calls to `http://localhost:4030/mcp/all`:
  - The key: a throwaway master key on local-store, made through `HubClient :issue` and kept
    in a 0600 file. It was never printed, and it was revoked after.
  - `find_tools "save a note"` answers `knowledge.save` first, and no `:add` is listed.
  - A memory of second-store, no text, or `memory_id: "nope"` is refused at once, with no card.
  - With no memory the call asked, and a person approved the one card. `decision_status`
    answered the note in `My notebook` (`scope: personal`, `needs_approval`).
  - The server log shows only the warnings of my own malformed `find_tools` calls.

## Open

- `describe_tool`'s example of `knowledge.save` holds only `title` (the one required input). A
  call sent as the example is refused before the card ("text: Write the text."), never after.
  `text` cannot be required, because a link or a file can stand in for it.
- The rest of #240 stays as `2026-12-20-knowledge-hub.md` says.
