# Handoff: Evals and the signals on All sites

2027-01-02, [#448](https://github.com/mishka-group/mishka_automation/issues/448), part B.

- **Done**: on All sites a master sees the suites, the runs, the examples and the tries of a model of every site, each with its
  site. The Site filter (`?site=`) narrows the whole page. The Triggers part of Settings lists every site's signals, each with its
  site.
- **Runs of every suite**: "Run every suite" and "Try a model" open a window with a Site field (`Evals.Page.RunForm`,
  `TrialForm`). The last full run is one row a site (`EvalFullRun :master_newest`, `Overview.fulls/2`), and each that goes on has
  its own bar. Stop works on the site of the run.
- **Try a model**: a model is a row of its site's provider, so on All sites a column of the table is the models of one name
  (`Evals.OnModel.matrix/2`), and its rows are the suites tried last.
- **One address, every site**: the address of a part's suite (`/evals/knowledge`) leads to the list searched for that part on
  All sites, since each site has its own.
- **Live**: the Evals resources and the signals are also announced on a topic of every site, which the pages follow on All sites.
  A page of one site leaves another site's news alone.
- **Files for agents**: `CHANGELOG.md` and the guide of Evals updated. `GLOSSARY.md`, `docs/INDEX.md`, `TODO.md`,
  `usage-rules/` and `FRICTION.md` not needed.
- **Next**: what a site has once in Settings, as one row a site, then Channels.
- **Questions for the owner**: none.
