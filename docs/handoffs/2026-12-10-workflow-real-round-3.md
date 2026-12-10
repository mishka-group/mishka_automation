# Handoff: workflow pages made real, round 3 (2026-12-10)

Branch `deps/jido-main-2026-12-08`, PR mishka-group/mishka_automation#123 (open, owner merges). Core rides core PR mishka-group/mishka_cms_core#180 (`feat/edge-colours-open`) for the Countdown hook; gervaz rides mishka-group/mishka_gervaz#64. CI waits on the guarded_struct release (owner: no release yet).

## What a person can do now

| Area | What works | Where |
|---|---|---|
| Connections | A connection's page opens at its slug (`/settings/connections/help-desk`), an old id address redirects; Replace the secret seals and tests it; a master on All sites sees its history; times in the site's zone | `resources/connection.ex`, `web/settings/connection*.ex` |
| Log export (#79) | Control room's Export the log: which events, format, levels; a job writes the file; counts only run lines and says receipts in view are not in it | `resources/log_export.ex`, `resources/__changes/make_log_export.ex` |
| Builder (#33, #20) | Publish window lists changes; Tell the owner on the Workflow tab; a step's "If it still fails" (in-order groups); group notes; a missing step type card; Compare two versions | `web/builder/`, `workflow/draft.ex`, `builder/compare_versions.ex` |
| Lua (#94 polish) | Help names record types in words; Test run's answer takes focus; it says an empty table comes back as `[]` | `script/help.ex`, `web/builder/script_try_part.ex` |
| Countdowns (#76) | Times left tick in the browser through core's `Countdown` hook (`LivePage.countdown`), no host import | `web/decisions/parts.ex` `time_left/1` |
| Receipts (#81, #82) | Each site keeps the receipts core verified (only when Automation is installed on the site); the Control room shows them as log lines with a stage trace | `resources/receipt.ex`, `hooks/save_receipts.ex`, `receipts/`, `web/control/receipt_parts.ex` |
| Browser test fixes | Runs "Waiting for a person" tile = runs in range; Show its stages never closes a trace; Overview 24 h tiles = the bars; failing workflow list line and banner agree; Projects "No project matches"; People loading and Try again; wording of run order and level cards | see `git log 5cd8967..c47e898` |

## To know

- Dev seeds install Automation through `Extensions.install` (`dev/samples.ex`), so `installed?` is true and receipts are kept. A local DB seeded before this needs one `Extensions.install(site, :mishka_automation, %{}, master)`.
- Receipts need core's global `agent.receipts` setting on (master only).
- Migrations are gitignored: host migrations `automation_connection_slug` (hand-edited to fill slugs before NOT NULL), `automation_log_export_*`, `automation_agent_receipts` ran in `../mishka_cms` only.
- A new route needs a forced compile (AGENTS.md Testing). FRICTION.md has the route, credo TagTODO, colocated hook and NOT NULL rows.
- `dev_samples_test` flake is fixed: sample calls stay under 23 hours old, and a test reads the bars an hour later to prove it.
- Phone width was not tested: Chrome's resize did not change the viewport in the tester's tab.

## Owner decisions waiting

- Runs page "24 hours" time option shows only when the address carries `range=24h`; a permanent option is the alternative. Runs export has no 24 h range.
- Design kit `Workflow.page` and `Runs.page` still say "The newest are first".
- Receipts: no `meta` stored; global or no-site receipts not saved; cap is app config; receipts are a parallel log source, so export and the 2-minute bars cover runs only; plain filters instead of gervaz; a run step's receipt row is not built.
- Countdown minutes round down. Tell the owner has no chat option. "If it still fails" only in in-order groups (together groups decide through their join rule). A builder note op. Credo TagTODO (disabled per line). Slug fill on existing installs.
- Projects search is not kept in the address (no `url_sync`).

## Next

1. Owner review on :4030, then merge gervaz#64, core#180, then automation#123.
2. #94 Lua and #92 M6 remain; AI parts stay Sample + TODO.md.
