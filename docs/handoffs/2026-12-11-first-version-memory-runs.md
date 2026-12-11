# Handoff: first version without AI, memory runs, all PRs merged (2026-12-11)

Everything up to `319d137c` is on `origin/master`; the owner pushed it. The sibling PRs are merged: mishka-group/mishka_cms_core#183 and #184, mishka-group/mishka_gervaz#67, mishka-group/mishka_cms_builder#73, mishka-group/mishka_blog#85 and mishka-group/mishka_installer#134. Every local sibling repo is on `master` and matches origin. `feat/automation-work` was deleted locally in each.

## State

- **Scope:** every page that is not AI works on :4030, as master and as site admin. The AI parts carry the Sample chip and a TODO.md line. Python, C++, Broadway (#143), #157 and #159 belong to milestone 0.0.2.
- **Memory runs (#142):** these are built.
  - The run mode, admission, the per-server cap set by a master in Settings, and a site's share that follows that cap.
  - The Control room Memory runs panel with its Servers tab, the Runs "How it ran" filter, and a workflow's own memory limits (#163, closed).
  - The Code view stale guard, and Activity lines for the cap, the memory sites list and a script language's sites list.
  - #142's checklist is not ticked; the owner reviews it.
- **Event taps (#161, closed):** they are ephemeral installer plugins. This needs mishka_installer 0.1.19 on Hex. Until then the installer is the sibling `mishka_dep`, and the owner releases it after Automation.
- **The last browser check (Sonnet, Chrome) found nothing broken.**
  - It checked the Tell chip by name, form layout, the Time/Cost headers, "Nothing changed.", the Servers table, the Sample chip on Describe, and blog and core forms with gervaz's new group gap.
  - Only "a failed run names its step" was not seen in the browser, because every failed run on the dev DB is an old seeded row. `engine/_helpers_test.exs` and `chunks_test.exs` cover it.
- **`mix ci` on master is green:** 2,723 tests, dialyzer clean, no hex.audit advisory. `decimal` was bumped to 3.2.1 in every lock.

## Guides (artifacts)

- `docs/artifacts/automation-test-guide/` (published privately as "Mishka Automation: test it page by page"):
  - 14 sections, 64 screenshots of :4030 with numbered boxes, 167 checks;
  - Pass/Broken marks per role, kept in the viewer's browser, and a copyable report.
  - The capture scripts (Playwright, signs in with the local test accounts) are kept in the owner's mymemory backup, not in this repo. Recapture after a UI change and republish.
- `docs/artifacts/workflow-builder-guide/` is unchanged.

## To know

- **Builder CI** stays red until a core release: builder's `master` uses core's `code(language:, write:)` setting (`dev/graph_demo.ex:356`), which core 0.0.8 on Hex lacks.
- **Local blog and document suites** fail against the sibling core: blog has `name has already been taken` on permissions, and document has `column "name" does not exist`.
  - Blog CI against Hex core passes, and the core PRs added no column or seed.
  - Not yet checked against core `master` alone. FRICTION.md has the row.
- **Dev DB scratch rows** from browser tests: E2E memory 1 and 2, "(copy)" drafts, the draft "e2e code guard check", the archived "Remove unused libraries (copy)", and extra Activity LIMITS lines. The DB is disposable.
- **Host :4030:**
  - The latest host migration batch is `automation_round18`.
  - The host's `mix.lock`, config and `mix.exs` stay uncommitted.
  - Automation's own `mix.lock` stays uncommitted.

## Next

1. The owner tests with the test guide and pastes its report. Each Broken line gets: Haiku/Sonnet verifies, Opus fixes, then a commit on local master.
2. Releases (owner): gervaz, core, builder, blog, installer 0.1.19. Then bump Automation's deps off the siblings.
3. Tick #142's checklist with the owner; it needs ADR 0012 and the benchmark numbers.
4. Then the AI parts and MCP (milestone after this version), starting from the Sample rows in TODO.md.
