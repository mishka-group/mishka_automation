# 2026-12-02: workflow pages, the follow-up fix wave (fu)

Branches `fix/followups-1-core`, `-engine`, `-pages`, `-pages2`, merged into
`feat/stage-0-ground-work`. Read the track handoffs first: this file lists only what the wave
changed and what is still open. Every item has its own commit and test (named in the commit).

## Engine (`fix/followups-1-engine`)

| Item | Now |
|---|---|
| First job ran twice (`:execution_busy`) | Run and Branch `:advance` jobs are unique by primary key (`EnqueueAdvance.one_job/0`); every journal line of one moment has a `RunEvent.key` (identity `:one_per_key`, a second write is kept, not doubled); a wait has `Wait.key`, so a second piece finds the open card; `Piece.Busy` lets Oban try again later. Test `engine/first_job_test.exs` |
| `:expire` after the run moved on | `Changes.Expire`: an ended run or branch cancels the wait and wakes nothing; telemetry `[:mishka_cms, :automation_wait, :skipped]`. Test `engine/expire_test.exs` |
| Refusal with no pipe | an approval or question rejected or ended with no pipe for it stops the run (`cancelled`, journal "… The run was stopped."). Test `engine/refused_test.exs` |
| "When it ends: ask the next person / the owner" | an ended card goes on (`card_passed` line, `Notices.given`, telemetry `[:mishka_cms, :automation_card, :passed_on]`); workflow `card_then` wins, `stop` falls back to the site's `automation.cards.on_end`. Test `engine/card_end_test.exs` |
| Oban `:fail` | writes its `run_failed` line, keyed. Test `journal_lines_test.exs` |
| Chunk lane hooks | before/after/on_error run per item (hook data gains `item`); 5.5 queries per item at 1000 items, as before. Test `engine/chunk_hooks_test.exs` |
| Start again | `resume_at/3` writes "Started again from {step}" (`run_restarted`) and uses no loop round. Test `engine/resume_at_test.exs` |

## Pages (`fix/followups-1-pages`, `-pages2`)

- `Run.shown_state` has `:timer` ("Waits for its time"), from two `exists` aggregates; State filter `timer`.
- Workflows on All sites counts every active site from `SiteState` before the page connects.
- `MishkaAutomation.People` + `Calculations.PersonText` (`# core:`): a master reads as their address
  to masters with the user area, "a master" to everyone else (no policy changed).
- Runs search matches the starter's address (a site's own people only, every address for a master on All sites).
- Runs head buttons are `:header_action` parts of `Plugins.RunsPage`.
- One step type: Runs today follows `Topics.runs/1`; Its form lists the site's connections.
- One run's Config draws the type's Setup form in a disabled fieldset (`Typed.setup_defaults/2`).
- Connections count is put in `Sidebar.Counts` on create/destroy (`Changes.CountConnections`); the
  empty table draws a design icon through `UIAdapter.empty_state/1` (needs gervaz 9732673).
- Triggers: tiles in one `Ash.aggregate` (`Triggers.kind_counts/2`); an unmatched CMS event emits
  `[:mishka_cms, :automation_trigger, :unmatched]` and a debug line; `Triggers.fire/2` runs under an
  advisory transaction lock per workflow; the trigger window asks "Discard your changes?"
  (`{:workflow_window, :open | :close, id}` on One workflow).
- Decisions: a question with its own fields is answered through `Decisions.AnswerForm` (gervaz, `:key_map`).

## Core, gervaz, host (`fix/followups-1-core`)

| Repo | What |
|---|---|
| Core #167 | bell download links (`Notify.download?/1`), `Countdown` `warn=` (`data-warning` live), `Settings.seal/2`/`open/2`, `MishkaCmsCoreWeb.Live.Admin.Stepper` (eight states; Automation's two lanes deleted), `DownloadController.route/3` (Track A's controller deleted), inline-form tab guard (`Windows.attach(inline:)`, `RecordPage` `guard`), `tz` 0.28 set at boot when no database is set |
| Gervaz #55 | realtime `events:` on a table and each `also`; usage rule 9 (one form per resource, and why); `render_empty/1` passes the table's UI adapter |
| Host #102 | endpoint `Plug.Parsers` `body_reader: RawBody` |

Automation reads the site's zone from `automation.triggers.timezone` (the core has no site zone
setting): Triggers offer every zone, Runs' Today starts at the site's midnight.

## Open

- [ ] The wave's Chrome walk was not done (the owner asked to merge at once). Each agent's
      steps are in the wave's report.
- [ ] A refusal inside a branch (for-each with an approval per item) still ends that branch as
      succeeded; the group's rules decide (owner's call).
- [ ] `Workflow.card_then` defaults to `:stop`, so "not chosen" and "stop" look the same; a nullable
      value meaning "the site's" is the cleaner shape (owner's call).
- [ ] `Workflow.shown_state` still says "Waiting for you" for a delay (needs an aggregate over a
      calculation).
- [ ] 127.0.0.1 long polling: `assets/js/boot.js` `longPollFallbackMs: 2500` on a loaded machine
      stores `phx:fallback:LongPoll` in the tab's sessionStorage. Clear it or open a new tab; a
      dev-only larger value is the owner's call.
- [ ] A site time zone setting belongs in the core; Automation uses its trigger default until then.
- [ ] The host's endpoint change has no test (the host test DB cannot be set up here).
- [ ] Not taken: the "Editor:" and "Editor router:" items (another wave).
