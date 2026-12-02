# 2026-12-02: workflow pages, Track X (engine records)

Branch `feat/wf-x-engine-records`, merged into `feat/stage-0-ground-work`. Read
`2026-12-02-workflow-pages-track-0.md` first: this file lists only what Track X added on top of it.
Track X owns `lib/mishka_automation/engine/`.

## Contracts the other tracks finish on

| Contract | Where | Use |
|---|---|---|
| Journal and step log lines | `MishkaAutomation.Engine.Lines` (the sentences), `Journal.write/3` (the one writer) | kinds `run_started`, `step_started`, `step_done`, `step_retried`, `step_failed`, `step_waiting`, `wait_opened`, `gate_opened`, `gate_closed`, `chunk_step`, `run_resumed`, `run_finished`, `run_failed`, `run_cancelled`. `meta`: `attempt`, `visit`, `outcome`, `real`, `ms`, `until`, gate counts |
| Journal read | `RunEvent :journal` | lines with no step, plus a step's lines of `RunEvent.journal_kinds/0`: one row serves the step's Log tab and the run's journal |
| What a step received | `StepRun.input` (`Fragments.StepRunRecord`) | `settings`, `previous` (the output before it in the same job), `input` (the run's), `resume` (the answer it woke with); a secret's value is `"[hidden]"` (`Lines.received/1`) |
| Recorded, not done | `StepRun.recorded` | true when a sandbox run only wrote the step down; its output is `%{"recorded" => true, "would" => preview}` or `%{"recorded" => true, "answered_by" => "sandbox"}` |
| Sandbox lane | `MishkaAutomation.Engine.Sandbox.instead/3`, asked by `Engine.Step` for every piece and every chunk item | a step type with `effect` other than `:none` is not run; a `kind: :human` step opens no card; optional `StepType.preview/2` says what it would send (`Http.preview/2`) |
| Step hooks | `MishkaAutomation.Engine.Hooks`: `"automation:step:before_run"` (`stop:`), `"automation:step:after_run"`, `"automation:step:on_error"` | a plugin's `call/1`; a raise fails the step with a plain sentence |
| Hooks tab list | `MishkaAutomation.StepHooks.all/0`, `of_event/1` | the engine's own acts (`own?: true`) then the installer's plugins by priority |
| Checks before a start | `MishkaAutomation.Engine.BeforeStart` (`"automation:run:before_start"`, `refuse:`), from `Changes.StartRun` | site switch `automation.on` (Track H writes it), "already running" for a start that is not a person's, plugins |
| Go on at a step | `Engine.Advance.resume_at(run, step_id, actor: actor)` for a `queued` run; a step answering `"changes"` with `%{"back_to" => id}` for a running one (`Engine.Walk.send_back/2`) | both count `data["sent_back"]` against `Defaults.get(site).loops.default` (2); past it the cap's sentence. `Walk.sent_back(run, data)` tells a page whether one more round is allowed |
| Wake at the wait's own time | `Engine.Walk` queues the wait's `:expire` job with `scheduled_at: until` | a delay ends on time; the minute scheduler stays as the net |

### For Track B (One run)

- "Run again from this step": make the new run with the kept steps' data and `StepRun` rows (state
  `kept` is B's to add to the constraint), then call `Advance.resume_at/3` in the same transaction
  (an `after_action` of `:start_from`) so the job cannot run before it.
- The Log tab reads `RunEvent :of_step`; the journal `:journal`; the I/O tab `StepRun.input` and
  `output`; the sandbox marks `StepRun.recorded`.

### For Track D (Decisions)

- "Ask for changes": the approval step answers `{:ok, %{outcome: "changes", output: %{"back_to" =>
  step_id}}}` on its resume (Track D adds that answer to `StepTypes.Approval`); the engine sends the
  run back unless the step has its own `changes` edge. Offer it only while
  `Walk.sent_back(run, run.data)` is `{:ok, _}`.

### For Track G (One step type)

- The Hooks tab: `StepHooks.of_event/1` per event. The engine's own acts are listed, not plugins:
  they cannot be stopped.

## Fixed from the Chrome walk

- The builder's live link said "waits for a person" for every waiting run. It now reads the waiting
  step run's type: only a `:human` step says a person; others say `waits at "{step}" until its
  time comes`; the step log row says "Waits for its time".
- A delay advanced only at the next minute (the `:expire` scheduler). Each wait with a time now
  queues its own `:expire` job for that time.

## Checks

- `MIX_TEST_PARTITION=_wfx mix ci` green on the branch and on the merge.
- New tests: `journal_lines_test`, `step_hooks_test`, `before_start_test`, `sandbox_test`,
  `resume_at_test`, `wake_test`, a chunk line in `chunks_test`, the timer label in
  `builder/live_test`.
- Benchmark, `AUTOMATION_SCALE=1 AUTOMATION_POOL=40 mix test …/scale_test.exs --include scale`
  (1000 items, get then save, chunk lane), two runs each, on a machine shared with four other
  agents (so wall time is noise; queries are the measure):

  | | Run 1 | Run 2 |
  |---|---|---|
  | Before (69f7b7c) | 52.9 s, 5837 queries (5.8/item) | 44.8 s, 5717 queries (5.7/item) |
  | After (this branch) | 66.1 s, 5884 queries (5.9/item) | 35.9 s, 5604 queries (5.6/item) |

  The journal adds about 45 rows to such a run (run started, gate opened, one `chunk_step` line
  per step of each of the 20 chunks, gate closed, run finished), never one per item.
- Chrome on port 4016 (`mishka_cms_automation_wfx`, as master and as `admin@site-a.test`):
  - a sandbox run of an `http` step: the step run is `recorded`, its output is
    `{"would": {"method": "GET", "url": …}}`, the journal says "recorded, not done", and it took no
    network time; the same workflow run for real got example.com's page back (1.4 s);
  - a sandbox run of "Ask, then call": no card opened, "answered by the sandbox: approved";
  - a ten-second and a sixty-second delay woke one second after their `until` (02:38:10 →
    02:38:11, 03:36:18 → 03:36:19), not at the next minute;
  - the builder's live link during a delay: `Live: waits at "Pause a minute" until its time
    comes` (`scratchpad/screens/wfx-02-live-link-timer-wait.jpg`);
  - console clean; the server log's only error is the share-card image peer being killed on a
    restart (not Automation).
  - Chrome shares cookies across ports of one host, so another agent's sign-in on `localhost:<port>`
    signs this one out: the walk used `http://localhost.:4016` (a trailing dot is its own cookie
    host and the CMS still serves the `localhost` site on it).

## Not done, or open

- [ ] The step hooks run in the walker's pieces; the chunk lane (a for-each whose steps never wait)
      does not call them per item.
- [ ] "Level" in the checks before a start copies the level and refuses nothing: no level floor
      exists yet.
- [ ] A run stopped by Oban's `:fail` (its job failed for good) writes no journal line.
- [ ] A draft whose group key equals a step id (as engine tests write them) opens the builder with
      a 500 ("pause is used twice."): `Builder.Document.loaded/1` matches only `{:ok, _}`. The
      builder's own drafts never do this; seeds that do should use distinct keys.
- [ ] As master on "All sites" the Workflows page says "the 0 sites" and lists nothing until a site
      is picked (seen on this host; Track 0's page, not changed here).
