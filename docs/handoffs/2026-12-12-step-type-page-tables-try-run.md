# Handoff: step type page tables, Run it once in the sandbox, Trust matrix (2026-12-12)

Local `master`, not pushed; the owner pushes.

## Done

- **One step type, every list is a gervaz table, full width:** Its form and the Overview's short table (`StepTypeField`), Hooks (`StepTypeHook`, a hook's name opens the hook drawer), Used by (`StepTypeWorkflow`), Recent runs (`StepRun :of_step_type`, `step_run_admin.ex`). The in-memory ones (`Ash.DataLayer.Simple` + `read_in_process`) need `countable: false` and `show_total false`: Simple cannot count past one page.
- **A master on All sites** sees only "Pick a site" on Used by and Recent runs.
- **Try its form** has "Run it once in the sandbox": a hidden try draft (`:create_step_type_try`, `template_try: true`, swept after a day) and one sandbox run; the window shows the result and links to the run on that step (`?step=`). A check with no answer says why ("…inside this network…": Net refuses private hosts, so `http://localhost:4030/` is refused by design). Try workflows are left out of Used by and its count; their runs stay in Recent runs with the Sandbox tag.
- **Trust matrix:** the "After a failed check" row carries the Sample chip; the subtitle says the rule follows what a step does, and its risk class.
- Owner guide artifact "Trust and budgets, explained" (each block, data source, real data, when it changes); capture scripts in the owner's mymemory backup.

## Open

- #167 Recent runs live.
- Gervaz row `event` is stored but not drawn by the table template (only `path`) (mishka-group/mishka_gervaz#69, fixed on gervaz master 9a513df); the Hooks table now uses `row do event "open_hook"`.
