# Handoff: workflow pages made real, round 3 (2026-12-10)

Branch `deps/jido-main-2026-12-08`, PR mishka-group/mishka_automation#123 (open, owner merges). Rides core PR mishka-group/mishka_cms_core#180 (Countdown hook, pipe kind colours) and builder PR mishka-group/mishka_cms_builder#68 (edge tones, unique Audit row ids); gervaz#64 is merged. Host PR mishka-group/mishka_cms#108 adds Lua highlighting to the code box. CI waits on the guarded_struct release (owner: no release yet).

## What a person can do now

| Area | What works | Where |
|---|---|---|
| Connections | A connection's page opens at its slug (`/settings/connections/help-desk`), an old id address redirects; Replace the secret seals and tests it; a master on All sites sees its history; times in the site's zone | `resources/connection.ex`, `web/settings/connection*.ex` |
| Log export (#79) | Control room's Export the log: which events, format, levels; a job writes the file; counts only run lines and says receipts in view are not in it | `resources/log_export.ex`, `resources/__changes/make_log_export.ex` |
| Builder (#33, #20) | Publish window lists changes; Tell the owner on the Workflow tab; a step's "If it still fails" (in-order groups); group notes; a missing step type card; Compare two versions | `web/builder/`, `workflow/draft.ex`, `builder/compare_versions.ex` |
| Lua (#94 polish) | Help names record types in words; Test run's answer takes focus; it says an empty table comes back as `[]` | `script/help.ex`, `web/builder/script_try_part.ex` |
| Countdowns (#76) | Times left tick in the browser through core's `Countdown` hook (`LivePage.countdown`), no host import | `web/decisions/parts.ex` `time_left/1` |
| Receipts (#81, #82) | Each site keeps the receipts core verified (only when Automation is installed on the site); the Control room shows them as log lines with a stage trace | `resources/receipt.ex`, `hooks/save_receipts.ex`, `receipts/`, `web/control/receipt_parts.ex` |
| Lua Audit (#94) | Warns on a call the `lua` sandbox refuses (list read from the dep, so `os.time` passes) or an action a script may not call, with its line; an empty setting reads "Code is required." and its row puts the cursor in the field | `script.ex` `refused_calls/2`, `web/builder/audit.ex` |
| Lua loop and autocomplete (#94) | "Loop while Lua" pipe kind (shared sandboxed evaluator, cap still applies); Lua boxes offer what the place may call, per site (core `data-completions`, host#108 editor) | `pipe_kind/script_loop.ex`, `script/expression.ex`, `script/help.ex` `completions/2`, `web/ui_adapter.ex` |
| Compare versions | Keeps the picked versions after Compare; From newer than To says it reads backwards | `web/builder/versions_tab.ex` |
| Browser test fixes | Runs "Waiting for a person" tile = runs in range; Show its stages never closes a trace; Overview 24 h tiles = the bars; failing workflow list line and banner agree; Projects "No project matches"; People loading and Try again; wording of run order and level cards | see `git log 5cd8967..c47e898` |

## To know

- Dev seeds install Automation through `Extensions.install` (`dev/samples.ex`), so `installed?` is true and receipts are kept. A local DB seeded before this needs one `Extensions.install(site, :mishka_automation, %{}, master)`.
- Receipts need core's global `agent.receipts` setting on (master only).
- Migrations are gitignored: host migrations `automation_connection_slug` (hand-edited to fill slugs before NOT NULL), `automation_log_export_*`, `automation_agent_receipts` ran in `../mishka_cms` only.
- A new route needs a forced compile (AGENTS.md Testing). FRICTION.md has the route, credo TagTODO, colocated hook and NOT NULL rows.
- `dev_samples_test` flake is fixed: sample calls stay under 23 hours old, and a test reads the bars an hour later to prove it.
- Phone width: all 18 Automation pages fit 375 px with no sideways scroll (checked in the built-in browser; Chrome's window would not shrink).
- A Lua step and a group's Lua Done when were tried by hand in Chrome; History's "Go back to how it was" restores the draft.
- Builder follow-up for a cluster-wide hold: mishka-group/mishka_cms_builder#69.

## Owner decisions waiting

- Runs page "24 hours" time option shows only when the address carries `range=24h`; a permanent option is the alternative. Runs export has no 24 h range.
- Design kit `Workflow.page` and `Runs.page` still say "The newest are first".
- Receipts: no `meta` stored; global or no-site receipts not saved; cap is app config; receipts are a parallel log source, so export and the 2-minute bars cover runs only; plain filters instead of gervaz; a run step's receipt row is not built.
- Countdown minutes round down. Tell the owner has no chat option. "If it still fails" only in in-order groups (together groups decide through their join rule). A builder note op. Credo TagTODO (disabled per line). Slug fill on existing installs.
- Projects search is not kept in the address (no `url_sync`).
- #92 m9: which page "Find one among the extensions" opens, and which permission shows it.
- #92 stale-stamp save: an Automation draft stamp + core `save/2` ctx + builder handoff carrying it, or leave it.
- Lua: allow-list is the `lua` dep's sandbox; a call through another name (`local e = os.execute`) is not caught by the Audit (the run still refuses it).

## Next

1. Owner review on :4030, then merge core#180, builder#68, automation#123, host#108.
2. #94 is done (only `mix ci`, waiting on guarded_struct, and the parked AI Assistant part remain); #92 M6 is built (tick after merges); #92 m7 and m11 are done on builder#68; m9 (which install page) and the stale-stamp save (three-repo design) wait for the owner; m16 is a later feature. AI parts stay Sample + TODO.md.
