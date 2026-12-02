# 2026-12-02: workflow pages, Track A (Runs, #29)

Branch `feat/wf-a-runs`. Read `docs/agents/admin-pages.md` ("The table of runs") first; this file
lists what Track A built, the contracts other tracks use and what is left open.

## What the page does

`/admin/dashboard/automation/runs` (`MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index`):

- Five tiles (running now, waiting for a person with the oldest card's time left, failed and in how
  many workflows, finished well and its share, sandbox runs), each a filter, pressed again it
  clears. Read by `MishkaAutomation.Run.List.tiles/2` in a `Panel` block: three queries (one grouped
  `Ash.aggregate` over runs, one over open decision waits, one workflow count).
- Filter row: search (workflow, project, starter label, run number with or without comma or `#`),
  State, Project, Started by, Time (today, 7 days, 30 days). All in the address (`state q project
  by range`); "Clear the filters" keeps the range.
- The list: `MishkaAutomation.Run`'s gervaz table (`Fragments.RunsAdmin`, template
  `Templates.RunRows`): 14 rows, "Load older runs" adds 8 (`MishkaAutomationWeb.Runs.Pages`
  overrides gervaz's `build_page_opts/4`), heading "All runs" / "{n} runs match", footer "Showing the
  newest n of total …", the error bar with "Try again" when a later page fails (rows stay), empty card
  with its two texts, skeleton after 0.2 s, lavender wash on a row that arrives.
- Live: the table's own realtime (prefix `automation:run`), tiles read again per burst through
  `LivePage.heard_row/4` (+ `Topics.cards/1`), Pause live with the band.
- Export: `MishkaAutomation.RunExport` (gervaz form in the export window). Today and 7 days are made
  in `:make` and downloaded through a hidden `<iframe>` (no JS); 30 days are made by the AshOban
  trigger `:build` (queue `automation`) and `MishkaCmsCore.Notify` puts "Your export is ready" with the
  link in the bell. Files are swept hourly after 7 days (`:sweep`). The file is served by
  `MishkaAutomationWeb.RunExportController` at `/admin/dashboard/automation/runs/exports/:id`, read
  under the export's policy (only its maker).

## Contracts for other tracks

| Contract | Where |
|---|---|
| Run list read | `Run :list` / `:master_list`, args `q state project_id by range workflow_id extra` |
| Filters, words, tiles | `MishkaAutomation.Run.List` (`states/0`, `starters/0`, `ranges/0`, `tiles/2`, `read/2`) |
| Reusable table (Track C's Runs tab) | `MishkaAutomationWeb.Runs.Table`: `parts/2`, `names/0`, `params/2`, `table/1` (slots `:filters`, `:head`), `handle_row_action/3`; filter `workflow` keeps it to one workflow; the page answers `"clear"` and `"runs_row_action"` |
| Plugin points | `admin:page:parts` on `automation.runs` / `automation.workflow.runs`: `:column`, `:row_action`, `:filter`, `:header_action`; `automation:runs:filters` (a plugin filter applies itself to the query); `automation:export:columns` (`MishkaAutomation.Run.Export.Group`) |
| Export | `MishkaAutomation.make_run_export/2`, `Routes.export_path/1` |
| Telemetry | `[:mishka_cms, :automation_runs, :tiles]`, `[:mishka_cms, :automation_export, :made]` |

## Edits outside Track A's own files (say so at the merge)

- `routes.ex`: one `:get` route for the export file, and `Routes.export_path/1`, under a "Track A"
  comment. No other way to hand the browser a file; Track 0's table named "a core controller route
  + signed token" as Track 0's job and it was not built. `# core:` candidate if another extension
  needs downloads.
- `run.ex`: one `fragments:` line, and the policies: reading now also takes the run area
  (`admin:dashboard:automation:run`, the Runs page's own gate), the non-read actions keep the
  workflow area only, and the site check covers `:list`.
- `wait.ex`: one `fragments:` line (`Fragments.WaitCards`, read `:cards`).
- `__calculations/started_by_text.ex`: `text/2` is public. Its own load reads the run again through
  the primary `:read`, which needs a tenant, so a master's read across sites (`:master_list`)
  could not load `started_by_text`; the list loads `started_by: [:email]` and calls `text/2`.

## Checks

- `MIX_TEST_PARTITION=_wfa mix ci`; Track A's suites: `run_list_test`, `run_export_test`,
  `runs_page_test`, `runs_parts_test` (33 tests).
- Chrome on port 4017 (`mishka_cms_automation_wfa`, host worktree `../mishka_cms_wfa` whose
  `__extensions/mishka_automation` is this branch), as `master@example.com` on All sites and as
  `admin@localhost.test`: tiles and their filter, every select and the range in the address, search
  by `#35`, Load older runs (14 then 22 of 35), Export today (the file downloaded with 20 lines, toast
  "The file with 20 runs is ready.") and 30 days (toast, then "Your export is ready" in the bell, its
  link downloads 35 lines), a run started in a second tab arrives at the top with the wash and moves
  step by step, Pause live counts the changes and Resume applies them, the site admin sees no Site
  chip, a row opens One run. Console and server log clean. Screenshots
  `scratchpad/screens/wfa-*.jpg`.

## Not done, or open

- [ ] "One row for each workflow" among the live runs (#29's order) is not built: live runs are all
      on top, newest first.
- [ ] "{n} newer runs" on other pages: the list is one page that grows, so a new run always lands on
      top; nothing to count.
- [ ] Today is the UTC day, not the site's time zone.
- [ ] Search does not match the starter's email (a site admin may not read it, as on Workflows).
- [ ] The waiting tile counts with the waits' read policies, so a holder of the run area alone (no
      workflow area) sees 0 waiting.
- [ ] Export bodies live in a `binary` column (no private file store in the core). A month can be
      tens of MB; move to a store when the core has one.
- [ ] The page's own Export and All workflows are drawn in the head, not registered as
      `:header_action` parts of its own.
- [ ] #76's "one small process per site" for counters is not built: one grouped read per burst.
- [ ] A run waiting on a timer (`delay`) shows "Waits for a person": `Run.shown_state` maps every
      `waiting` to `:wait` (Track 0's calculation). It needs the wait's kind.
- [ ] The bell's link to the file is a plain navigation, so the page that clicked it loses its live
      socket until reload (the core's bell; a `download` attribute on file links would keep it).
- [ ] Phone width was not shot: the shared Chrome window did not narrow (as in Track 0).
