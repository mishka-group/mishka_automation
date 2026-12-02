# 2026-12-02: workflow pages, Track 0 (contracts and shared pieces)

Branch `feat/wf-0-contracts`, merged into `feat/stage-0-ground-work`. Core commits are on
`feat/extension-oban-queues` (PR #167, open). Read `docs/agents/admin-pages.md` first: it is the
how-to; this file is the list of exact contracts the other tracks plug into.

## Contracts in the core (`mishka_cms_core`)

| Contract | Module / name | Use |
|---|---|---|
| Parts event | `"admin:page:parts"`, `MishkaCmsCoreWeb.Live.Admin.PageParts` | `all(page, kind, context)`, `pick/2`, `find/2`, `count/2`, `loads/1`, `handle/4`, `<PageParts.part part= id= record= context=>` |
| Part shape | `PageParts.Part` (guarded_struct) | `key label order permissions component render count shown? loads handle area icon tone`; `render` must use `~H` |
| Slots | `PageParts.kinds/0` | `:tab :panel :fact :column :filter :row_action :bulk_action :header_action :menu_item :section :banner :card_action :setup_step` |
| Plugin contract test | `MishkaCmsCore.Test.PagePartsCase` | `use …, plugin:, page:, kind:` (`own: true` for our own plugin, `context:`, `record:`) |
| Record frame | `MishkaCmsCoreWeb.Live.Admin.RecordPage` | `frame/1` (slots `:pill :sub :actions :menu`), `head/1`, `tabs/1`, `more/1`, `not_here/1`, `tab/2`, `tab_path/3`, `tab_links/4` |
| Panel | `MishkaCmsCoreWeb.Live.Admin.Panel` | `read(socket, key, fn -> {:ok, v} \| {:error, r} end)`, `<Panel.panel :let={v} async={@key} key={:key}>`; event `panel_retry` is answered by its hook |
| Drawer | `MishkaCmsCoreWeb.Live.Admin.Windows` | `<Windows.drawer id= title=>`, `Windows.open(socket, id, :drawer)`, `close/2` |
| Typed name | `MishkaCmsCoreWeb.Live.Admin.Ask` | the existing `answer:` option (no new `confirm_text:`) |
| Pause live | `LivePage.hold/1`, `release/1`, `held/1`, `live_toggle/1`, `live_band/1` | assign `@live_held`; events `live_hold`, `live_release` answered by `follow/3`'s hook |
| Countdown | `LivePage.countdown/1` + core hook `Countdown` (`assets/js/admin_hooks.js`) | `<LivePage.countdown id= at={dt} done=>` |
| Copy | `LivePage.copy/2` + `mishka:copy` listener | `phx-click={LivePage.copy(text)}`; toast "Copied." when `Toast` is attached |
| Sidebar count | `MishkaCmsCore.Sidebar.Counts` (existed) | `put/3`, `put/4` for `automation.decisions` |
| Telemetry | `[:mishka_cms, :page_parts, :asked]`, `[:mishka_cms, :panel, :retried]`, `[:mishka_cms, :live_page, :released]` | |

## Contracts in Automation

| Contract | Where |
|---|---|
| Run number, shown state, started by | `MishkaAutomation.Resources.Fragments.RunNumber`: `Run.number` (per site from 1, identity `:number_in_site`, `Changes.PutNumber`), `started_by_label`, `shown_state` (`:run :wait :fail :ok :asked :stopped :sandbox`), `started_by_text` (`Calculations.StartedByText`); `started_by_kind` gained `:source` |
| Run words | `MishkaAutomationWeb.Run.Words`: `number/1` ("#48,214"), `state/1`, `started_by/1`, `progress/1`, `duration/2` |
| Journal | `MishkaAutomation.RunEvent` (`seq` bigserial, `run_id`, `step_run_id`, `kind`, `message`, `meta`, `at`); reads `:journal`, `:of_step`, `:after_seq`; code interfaces `run_journal/2`, `step_log/2`, `run_events_after/3`; the one writer `MishkaAutomation.Journal.write(run, kind, message:, step_run:, meta:)`; telemetry `[:mishka_cms, :automation_journal, :written]` |
| Topics | `MishkaAutomation.Topics`: `runs/1`, `run/1`, `run_events/1`, `workflows/1`, `workflow/1`, `cards/1`, `signals/1` (Track E publishes), `triggers/1` (Track E publishes) |
| AI-only switch | `MishkaAutomation.Features.on?/1` (`:spend :evals :checks :chat :assistant :knowledge`, all off) |
| Run parts | `Components.run_segments/1` (for `step_bar/1`), `Components.lane/1` (`orientation: :horizontal \| :vertical`, `selected`, `event`), `Components.serif_font/0` |
| Workflow actions | `MishkaAutomationWeb.Workflow.Actions`: `with_workflow/3`, `opts/2`, `ask_pause/2`, `pause/3`, `resume/2`, `ask_archive/2`, `archive/3`, `restore/2`, `undo/3`, `each/3`, `refused/2`; the page answers `"do_pause"`, `"do_archive"` |
| Addresses | `MishkaAutomationWeb.Routes.workflow_path/2`, `run_path/1`, `step_type_path/1`, `builder_path/2` |
| Permission areas | `admin:dashboard:automation:run`, `…:decision`, `…:template`, `…:library`, `…:settings` and their `admin:api:` twins (`MishkaAutomation.Provision`) |

## The stub pages (each track replaces the body, never the route or the menu)

| Page | Module | File | Sidebar key | Gate | PageParts page |
|---|---|---|---|---|---|
| One workflow | `…Dashboard.Workflows.Show` | `lib/mishka_automation_web/live/admin/dashboard/workflows/show.ex` | `automation.workflows.show` (marks Workflows) | workflow | `automation.workflow` (tabs drawn) |
| Runs | `…Dashboard.Runs.Index` | `…/runs/index.ex` | `automation.runs` (under Workflows) | run or workflow | `automation.runs` |
| One run | `…Dashboard.Runs.Show` | `…/runs/show.ex` | `automation.runs.show` (marks Runs) | run or workflow | `automation.run` |
| Decisions | `…Dashboard.Decisions.Index` | `…/decisions/index.ex` | `automation.decisions` (under Automation, count) | decision or workflow | `automation.decisions` |
| Templates | `…Dashboard.Templates.Index` | `…/templates/index.ex` | `automation.templates` (under Workflows) | template or workflow | `automation.templates` |
| One step type | `…Dashboard.Library.StepType` | `…/library/step_type.ex` | `automation.library.step` (marks Workflows) | library or workflow | `automation.step_type` |
| Settings | `…Dashboard.Settings.Index` | `…/settings/index.ex` | `automation.settings` (under Automation, last) | settings | `automation.settings` |

`…` is `MishkaAutomationWeb.Live.Admin.Dashboard`. A changed route needs the host's router compiled
again (`mix compile --force` in a test run, a restart of the host).

## Checks

- Automation: `MIX_TEST_PARTITION=_wf0 mix ci` green on the branch and on the merge.
- Core: `page_parts_test`, `record_page_test`, `panel_test`, `windows_test`, `live_page_test`, the
  JS suite (`bun run test` in `assets/`); credo and credence flag only older files; dialyzer warns
  once, on the older `Windows.show/3` spec.
- Chrome on port 4015 (`mishka_cms_automation_wf0`, a host worktree whose
  `__extensions/mishka_automation` is this branch's worktree), as `master@example.com` and as
  `admin@localhost.test`: the seven addresses open with their head, trail and lit entry; an unknown
  id is "not here"; the Workflows page pauses with Undo, resumes, and Run now starts run #2 whose
  toast opens One run. Console and server log clean. Screenshots `scratchpad/screens/wf0-*.jpg`.

## Not done, or open

- [ ] Phone width was not shot: the Chrome window did not narrow in time for the screenshot.
- [ ] The Pause question's Cancel button draws with no words on the Workflows page (gervaz's
      question window, older than this branch).
- [ ] A site admin reads "Started by someone, by hand" for a master's run: the master's email is
      not theirs to read (the User policy), so the phrase has no name.

- [ ] The Oban tables of a fresh host database come from no generated migration: the host check DB
      needed `Oban.Migration.up/0` run once by hand (no file written).
- [ ] `automation:wait:changed` (every site's cards) was not added: `LivePage.follow/3` follows
      every active site's own topic for a master on All sites.
- [ ] Gates: each page takes its own area or the workflow area (Settings only its own). The owner
      may want the new areas alone.
