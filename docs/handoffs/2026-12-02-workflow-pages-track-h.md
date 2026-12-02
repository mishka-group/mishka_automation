# 2026-12-02: workflow pages, Track H (the Settings shell and limits, #31)

Branch `feat/wf-h-settings`. Read `docs/agents/admin-pages.md` and the Track 0 handoff first; this
file lists what Track H added and the contracts other tracks plug into.

## What exists now

| Piece | Where | Note |
|---|---|---|
| Settings page | `MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index` | side menu of `automation.settings` `:section` parts with counts, `?section=` (unknown opens the first), "Settings for" site select (the core's pick, `AdminSite.keep/2`, top bar follows), the switch, the rose band, toasts and questions |
| Automation's own section | `MishkaAutomationWeb.Settings.Parts` (plugin on `admin:page:parts`), `MishkaAutomationWeb.Settings.Limits` (LiveComponent) | Limits at order 50; Track I's Connections take 20, Track E's Triggers 30 |
| The switch | `MishkaAutomation.Switch` (`on?/1`, `why/1`, `off/3`, `on/2`), settings keys `automation.on`, `automation.on.why` | written with `Settings.put_as/4` as the person; telemetry `[:mishka_cms, :automation_switch, :changed]` |
| Starts refused while off | `Resources.Validations.SiteOn`, fragment `Resources.Fragments.SiteSwitch` on `Run` (`validate … on: [:create]`) | every create of a run, by any action: Run now, a trigger, another extension |
| Gate of every `automation.` setting | `Plugins.AutomationSettings`: one `match: :prefix` definition, permission `admin:dashboard:automation:settings` (or its API twin) | the run limit and "count waiting" are no longer drawn on the CMS's Settings page: they moved into Limits |
| Site limits | `MishkaAutomation.SiteLimits` (`rows/1`, `values/2`, `check/2`, `save/4`, `reset/3`, `journal_days/1`), event `automation:settings:limits` | rows: Longest run (hours, 0 to 720, 0 no limit), Count time waiting for a person, Items in one loop (1 to the ceiling), Keep the journal for (7 to 730 days); telemetry `[:mishka_cms, :automation_settings, :saved]` |
| Limits form | `MishkaAutomation.Settings.LimitsForm` (gervaz, one `:key_map` field fed by the rows) | external Save, `notify_dirty`; a refused row is one sentence under the field |
| Defaults order | `Defaults.get/1`: built-in < config < the site's (or every site's) setting < `automation:limits`; `Defaults.shipped/0` | `groups.max_items` joined `runs.max_seconds` and `runs.count_waiting` |
| Compile with the site | `Workflow.Draft.compile/2`, `definition/2` (site optional) | publish and a sandbox start pass the workflow's site, so a site's "Items in one loop" fills a group that sets none |
| Typed limits only | `Workflow.Draft.of/1` drops limits that are empty | a published or restored draft never holds a limit nobody typed, so the site's run limit holds (the old 86400 came from the Definition default plus this) |
| Journal trim | fragment `Resources.Fragments.JournalTrim` on `RunEvent`: AshOban scheduled action `:trim` at 03:17, one job per active site (`Resources.Actions.TrimJournal`) | telemetry `[:mishka_cms, :automation_journal, :trimmed]` |

## For the other tracks

- **Track E (Triggers part):** answer `admin:page:parts` for `page: "automation.settings", kind:
  :section` with `key: "triggers"`, `order: 30`, a LiveComponent. The page forwards every message
  it does not handle to the shown part as `send_update(component, id: "settings-section",
  heard: message)`; a part asks a question with `send(self(), {:settings_ask, confirm, fun})`. A
  trigger's start goes through `MishkaAutomation.start_run`, which the switch already refuses.
- **Track D (card expiry):** add a row on `automation:settings:limits`
  (`MishkaAutomation.SiteLimits.Row`, key under `automation.`, `unit: "hours"`, `scale: 3600`).
  It is drawn, checked and saved with the rest, and gated by the same area.
- **Track X:** the plan's "site switch on" check before a start is done by the `SiteOn`
  validation on every create of a run, so `automation:run:before_start` need not check it again.
  The engine's runtime reads of `Defaults.get()` (`engine/branches.ex`) take no site; a site's
  limits reach a run through what was compiled at publish. One line there
  (`Defaults.get(state.run.site_id)`) would let a lowered ceiling hold a run that is going.
- **Track I:** Connections is a `:section` part at order 20.

## Checks

- `MIX_TEST_PARTITION=_wfh mix ci` green.
- Tests: `test/mishka_automation/switch_test.exs`, `site_limits_test.exs`, `journal_trim_test.exs`,
  `test/mishka_automation_web/settings_page_test.exs` (repeated 20 times, no failure),
  `engine/run_limit_test.exs` updated.
- Chrome on port 4024 (`mishka_cms_automation_wfh`): see the report.

## Not done, or open

- [ ] "Runs at once on this site" is not shown: Oban (without Pro) limits a queue, not a site.
- [ ] "Rounds of a loop" is not a row: `loops.default` is read by nothing; `loops.max` is read
      without a site in the builder and the draft check.
- [ ] The design says "A lower limit takes effect at once, also for runs that are going"; a run
      keeps the time limit it started with, and the card says so.
- [ ] Per-row errors and amber edges: gervaz's `:key_map` draws one error under the field (one
      sentence per refused row) and the amber edge is on the whole card.
- [ ] The design's site select toast is a flash after the page mounts again.
- [ ] Header buttons "People and roles" and "Levels and budgets" are hidden (their pages are not built).
