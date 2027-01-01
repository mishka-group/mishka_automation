# Handoff: Checks and learning in tabs

2027-01-01, [#420](https://github.com/mishka-group/mishka_automation/issues/420), ADR 0102.

- **Done**: the page is four tabs with an address each. `Checks.Section` says what a section is given, hears and may
  answer. Packs, checks, findings, lessons and prompts open from the address alone.
- **Where**: `Hooks.ChecksPage` names the sections, their tab (`area`) and the tabs. `Checks.Index` draws the top and the
  shown tab, and tells a change to what is drawn. `Routes.checks_tab_path/2` makes every link into the page.
- **Reads**: `Evals.Findings.views/3` is one query for all the counts of the list, `standing/4` one for what each check and
  pack found, `Evals.Packs.users/4` two for the workflows of a pack.
- **Files for agents**: `CHANGELOG.md`, `GLOSSARY.md`, `docs/testing-plugins.md`, `docs/INDEX.md`, guide 11's text and ADR 0102
  updated. `TODO.md`, `usage-rules/` and `FRICTION.md` not needed.
- **Next**: the rest of #420, and new pictures for guide 11.
- **Questions for the owner**: none.
