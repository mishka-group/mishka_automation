# Handoff: Checks and learning in tabs

2027-01-01, [#420](https://github.com/mishka-group/mishka_automation/issues/420), ADR 0102 and 0103.

- **Done**: the page is four tabs with an address each. `Checks.Section` says what a section is given, hears and may
  answer. Packs, checks, findings, lessons and prompts open from the address alone.
- **Where**: `Hooks.ChecksPage` names the sections, their tab (`area`) and the tabs. `Checks.Index` draws the top and the
  shown tab, and tells a change to what is drawn. `Routes.checks_tab_path/2` makes every link into the page.
- **Reads**: `Evals.Findings.views/3` is one query for all the counts of the list, `standing/4` one for what each check and
  pack found, `Evals.Packs.users/4` two for the workflows of a pack.
- **What needs a person**: `Checks.Numbers` reads once for the page what the tiles, the tabs and the drawers show
  (`context.numbers`). `Evals.CheckHealth` counts a check's 30 days and says why it needs a look, `Evals.Repairs` in which
  round of a series a check passed (anything that asks "was it repaired" calls it), `CheckPack :set_check` and `:ask_check`
  keep what a person set.
- **Search and pick**: `Checks.Find` with `Evals.Page.ChecksSearch` and `Evals.Page.ChecksPick`, for any list of the page.
- **Files for agents**: `CHANGELOG.md`, `GLOSSARY.md`, `docs/testing-plugins.md`, `docs/INDEX.md`, guide 11's text and ADR 0102 and 0103
  updated. `TODO.md`, `usage-rules/` and `FRICTION.md` not needed.
- **Next**: the rest of #420, and new pictures for guide 11.
- **Questions for the owner**: none.
