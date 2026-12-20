# Handoff: Knowledge stage #239, linked sources (2026-12-20)

The plan is #228 (`docs/knowledge.md`, "Sources", "Freshness", "Verify"; ADR 0037). This stage is
on `master`; Blog's and Document's sources are on their open PRs (blog#99, document#100, branch
`feat/agent-tools-parity`).

## What is built

- **A linked source** is a plain map on `"knowledge:sources"` (`maps`), or a module
  (`use MishkaAutomation.Knowledge.Source`). `Source.all/0` checks each (Ash resource, read action,
  fields, `url` and `reach` shapes) and drops a bad one with `[:plugin, :dropped]`. Each becomes a
  memory system (`Knowledge.Systems.all/0`), so the memory form offers it; a memory of one keeps
  no notes (`KnowledgeNoteSave`) and its `system` is checked against the installed ones
  (`Validations.KnowledgeMemorySystem`).
- **Indexing**: `Knowledge.Index` reads the record through the source's read as the system
  (`Source.record/3`), so a draft is never indexed and a record that leaves the read is `gone`;
  title, address, reach and media type go on the item, reach into the pieces' hash.
- **Freshness**: `Triggers.Taps` carries `"knowledge:<key>"` beside the workflows' keys; a heard
  save or destroy runs `Follow.heard/3`, which upserts the item stale (`KnowledgeItem :follow`)
  and runs its index job. `KnowledgeItem :sweep` (AshOban, every 15 minutes, one job per site with
  a linked memory) follows new, changed and gone records (`Follow.sweep/1`).
- **Search**: hits of linked records are read again as the reader, one read per source
  (`Source.allowed/3`); a refused hit is dropped, told on `[:hit, :refused]`, refilled up to three
  rounds, and written as a "Not allowed" read for a run (closes #232's leftover).
- **Reach**: a list, an mfa, or `{:locks, field}` (`Source.lock_reach/1`, wildcards included; a
  calculation lock is loaded with the record).
- **Test kit**: `Test.KnowledgeSourceCase` (`use ..., source:` writes the contract test;
  `assert_indexed`, `refute_indexed`, `assert_readable`, `refute_readable`, `assert_reach`), and
  `Test.Knowledge.linked_memory!/3`, `sweep!/1`; `refute_leaks/2` checks linked hits too.
- **Blog** `Plugins.KnowledgeSources` (`blog.posts`, `:public_list`, `{:locks, :permissions}`,
  the post's page address) and **Document** `Plugins.KnowledgeSources` (`document.pages`,
  `:public_list`, `{:locks, :effective_permissions}`, the page's address under its parents).

## Tests

`knowledge/linked_test.exs` (test shelf in `test/support/knowledge_shelf.ex`, a paged read with a
policy), `knowledge/source_case_test.exs`, `knowledge/lock_reach_test.exs` (property),
`plugin_points_test.exs` (probes for sources, embedders, the space swap and the sections),
`cross_site_test.exs` (`:follow` is an engine write); blog and document
`test/.../plugins/knowledge_sources_test.exs` against their real records and reads.

## Open

- `cms.pages` and the Chrome check of #239's "Done when" (the core's Page has no visitor read).
- The Knowledge page's parts for a linked memory (card count, Notes empty state, the drawer's
  table), and a hand check with Blog and Document in the host on :4030.
- Document indexes pages of draft and older versions; the sweep reads every id.

All in TODO.md and FRICTION.md (2026-12-20).
