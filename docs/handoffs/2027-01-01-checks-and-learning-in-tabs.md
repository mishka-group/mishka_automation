# Handoff: Checks and learning in tabs

2027-01-01, [#420](https://github.com/mishka-group/mishka_automation/issues/420), ADR 0102 and 0103.

- **Done**: the page is four tabs with an address each. `Checks.Section` says what a section is given, hears and may
  answer. Packs, checks, findings, lessons and prompts open from the address alone.
- **Where**: `Hooks.ChecksPage` names the sections, their tab (`area`) and the tabs. `Checks.Index` draws the top and the
  shown tab, and tells a change to what is drawn. `Routes.checks_tab_path/2` makes every link into the page.
- **Reads**: `Evals.Findings.views/3` is one query for all the counts of the list, `standing/3` one for what each check and
  pack found, `Evals.Packs.users/4` two for the workflows of a pack.
- **What needs a person**: `Checks.Numbers` reads once for the page what the tiles, the tabs and the drawers show
  (`context.numbers`). `Evals.CheckHealth` counts a check's 30 days and says why it needs a look, `Evals.Repairs` in which
  round of a series a check passed (anything that asks "was it repaired" calls it), `CheckPack :set_check` and `:ask_check`
  keep what a person set. `Evals.PackRule` alone says what takes a second person, for a check and for a whole pack, and
  keeps the card; its `lost/3` says which security checks a draft no longer runs.
- **What a check is called in an address**: `Evals.Packs.entry/2`, `content/text.alt_text`. Findings and step checks keep
  where they were asked in `asked_in`, both packs for a check that two ask. Rows older than the column have an empty one, so
  they are found by no check; on a site whose old findings matter, set it once by hand:
  `UPDATE mishka_automation_findings SET asked_in = ARRAY[pack, pack || '/' || "check"] WHERE pack IS NOT NULL AND asked_in = '{}'`,
  and the same on `mishka_automation_step_checks`. It is right for the checks a plugin brings; those a site made go by their own id.
- **Search and pick**: `Checks.Find` with `Evals.Page.ChecksSearch` and `Evals.Page.ChecksPick`, for any list of the page.
- **Lessons**: `Learning.LessonPick` keeps a list of lessons to words, a workflow, a step or those that got worse, for
  anything that lists them. `Learning.Week` counts this week and the one before in the same queries.
- **Knowledge**: a lesson's note and its place on the page lead to each other (`Knowledge.NoteTabs.lesson/1`).
- **What it cost and how far it came**: `Evals.CheckSpend.month/1` adds up the 30 days in three queries, read with the
  page's numbers. `Checks.Path` draws the six marks of a lesson and of a prompt version. `Learning.Prompts.suite/2` says what
  a change is tried on.
- **Agents**: `Checks.Agent` with its body `Resources.Actions.ChecksAgent`, the tools in `Hooks.HubTools`, the group in
  `Hooks.HubGroups`. `Knowledge.Lesson.suggest/3` keeps a proposal, with the repository the step's coding task
  worked on. `lessons.active` answers what `Learning.Lessons.in_reach/2` reads, as a run gets it.
- **Every site at once**: `Evals.EverySite` says on how many sites a pack is on and how each has it, and names the
  checks that need a look on any. `Checks.PackSites` draws the row a site. `Scope.at/2` says who a master is on a
  record's own site, `everywhere/1` who reads one by its address; a section never sends the page's actor to a record of
  another site. The reads are the same number for any number of sites, which a test holds.
- **Files for agents**: `CHANGELOG.md`, `GLOSSARY.md`, `docs/mcp-hub.md`, `docs/knowledge.md`, `docs/testing-plugins.md`, `docs/INDEX.md`, guide 11's text and ADR 0102 and 0103
  updated. `TODO.md`, `usage-rules/` and `FRICTION.md` not needed.
- **Next**: the rest of #420, and new pictures for guide 11.
- **Questions for the owner**: none.
