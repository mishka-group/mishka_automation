# Handoff: an archived workflow is a soft delete

2026-12-28. ADR 0058, "How an archive is written". Built on mishka_gervaz 0.0.18-alpha.1 and mishka_cms_core
0.0.11-alpha.4.

- **Done**:
  - `:archive` and `:master_archive` of `Workflow` are AshArchival's soft destroys. Call them through
    `Scope.archive/3` or `MishkaAutomation.archive_workflow`, never `for_update`. Every other destroy is named in
    `exclude_destroy_actions`, and the reads that keep archived rows in `exclude_read_actions`.
  - A tool's class and undo ask the action's own `soft?` (`Tools`), and a dry run says "update" for any soft destroy.
  - Archived on the Workflows list is the table's archived view, `scope=archived` in the address. `Lanes.counts/2` gives
    every number over the list.
- **Left as it was, and why**:
  - The state chips stay the page's own buttons. gervaz's `filter_tabs/1` would need an adapter of this table alone, as
    the hub's tables have a `state` filter too, and a hook that tells the page: more code, the same reads.
  - The empty list stays ours: gervaz's has one line and a link, ours names the words searched and clears the filters.
  - A trigger's removal stays `removed_at` (ADR 0058).
- **Before you migrate** a database with rows made by hand: the check in `CHANGELOG.md`, 0.0.1.
- **Checks**: `workflow/archive_test.exs`, `workflows_page_test.exs`, the hub, bots and page tests. Not opened in a browser.
- **Files for agents**: `CHANGELOG.md`, `FRICTION.md`, `docs/agents/ash.md`, ADR 0030 and 0058 updated. `GLOSSARY.md`,
  `TODO.md` and `usage-rules.md` are not needed.
- **Next**: a page past the last one, such as `?page=99`, says "No workflow matches". It said so before too.
- **Questions for the owner**: none.
