# Handoff: the workflow pages use the shared parts

2026-12-28. `docs/agents/admin-pages.md` is the guide.

- **Done**: numbers, percents and days go through `MishkaCmsCore.Localized`; how long ago through
  `Templates.WorkflowParts.ago/2`, the one copy. The eval suite of the Checks tab is a `Panel`. The selection bar follows
  the `visible` of each bulk action. The Versions tab is the view `:cards` of the table of `MishkaAutomation.Version`.
  A publish from a workflow's page calls `CallersGoOn`. `PutSettings` uses Ash's `OptimisticLock`, and the lists of
  `WorkflowStepTypes` use `has` and `intersects`.
- **Left as it is, on purpose**:
  - `Changes.DropRuns` and `DropTalk`: `cascade_destroy` runs as the actor, so `:drop_with_workflow` would need a policy
    that opens it, it returns every column of each run, and a talk has no relationship to its workflow.
  - `CountWorkflows`: it already is `Ash.count`; counting per site with it is one query for each site.
- **Queries of the Versions tab**: 6 to open (5 when all versions fit), 6 for "Show older versions", which reads the next six
  only. It re-read every version before.
- **Guessed**: the three rows of 2026-12-28 in `FRICTION.md` about `CallersGoOn`, `Localized.ago` and the `view` of a table.
- **Files for agents**: `CHANGELOG.md` and `FRICTION.md` updated. `GLOSSARY.md`, `TODO.md`, `usage-rules/` and an ADR not needed:
  no new word, event or setting.
- **Days**: every page writes them with `Localized.date/3` or `datetime/3`, with `time_zone:` where the moment belongs to a
  named site. `SiteClock.text/3` stays for clock times, file names and what is kept in a record.
- **Next**: nothing.
- **Questions for the owner**: none.
