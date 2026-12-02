# 2026-12-02: workflow pages, Track B (One run, #57)

Branch `feat/wf-b-run`. Read `docs/agents/admin-pages.md` and the Track 0 and X handoffs first;
this file lists what Track B added and the contracts other tracks plug into.

## What the page does

`/admin/dashboard/automation/runs/:id?step=&tab=&follow=newest`
(`MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show`, template `show.html.heex`):

- Head on the core's `RecordPage.frame`: "Run #n", the state pill, a "Sandbox" pill, the chip
  "follows the newest run", the line under the title (workflow, when, who, version, level at the
  start); buttons Pause live, Stop the run (asks why; owner, publisher or master), Run again (the
  Run now form, the Workflows page's), Follow the newest run / Stay on this run, `:header_action`
  parts, Open the workflow.
- The lane (`Run.Parts.lane/1`): one stop per step of the definition the run follows, in #57's eight
  states with pill and meta line; a gate shows "7 of 10 branches".
- The panel of the run's state (`Run.Parts.panel/1`): running (step n of total, bar, elapsed),
  waiting for a person (the card's title, why it asks, its countdown, Open the card, and for
  someone who may answer Reject and Approve or "Approve and publish", with Decisions' question on a
  public or risky card; someone else reads "{names} can answer this"), waiting for its own time
  (a delay: the pill says Running and the panel counts down to it), failed (error, detail box, Open the
  step in the builder, Run again from this step), finished (took, asked or not, what the run made),
  sandbox (blue, the steps recorded, not done), stopped (who, when, why, Run again).
- The step record: head (kind tile, "Step n of total · follows the run / you picked this step",
  name, type key, state pill, time chip, "recorded, not done", Follow the current step, Change this
  step in the builder) and its tabs, `admin:page:parts` of `automation.run` `:tab`: Log (the step
  run's `RunEvent` lines, a stream, a spinner row while it works), Input and output (cut at 1200
  characters with "show all"), Config (the step's settings from the run's version).
- "What each step did": one line per attempt, "round n" from the second, a press pins the record.
- Facts (Run, Workflow, Version, Level at the start, Started by, Trigger, Site for a master, Kept
  until, Started again from) and `:fact` parts; `:panel` parts; the journal (last nine lines,
  Copy, a caret while the run moves) in a `Panel` block with its skeleton and "Try again".
- Live: `Topics.run/1` (run, step runs, branches, lines) and the site's cards and runs (another
  workflow's runs dropped). A burst reads the run once and the lines after the last `seq` it holds
  (`RunEvent :after_seq`), so a missed or doubled message changes nothing; Pause live holds it.
  While following the newest run, a new run of the workflow moves the page to it.

## Contracts

| Contract | Where | Use |
|---|---|---|
| Who stopped a run | `Run.stopped_by` (`Fragments.RunPage`), `:cancel` relates its actor | "You stopped it" / "Stopped by {name}" |
| Who may stop | `run.ex` policy on `:cancel`: master, all of Automation, the workflow's owner, a publisher of its project | the page shows Stop to the same people (`WorkflowParts.may?/3`, `owner_id`) |
| Run again from a step | `Run :start_from` (`MishkaAutomation.start_run_from/2`), `Changes.StartFrom` | only a failed run; kept steps are `StepRun` rows in state `kept` (`StepRun :keep`), the journal says "{step}: kept from the run before", then `Advance.resume_at/3` in the same transaction; telemetry `[:mishka_cms, :automation_run, :restarted]` |
| Newer runs | `Run.newer_runs`, `newer_count`, `newest_id` | "{n} newer runs started since", Follow the newest run |
| The page's read and lane | `MishkaAutomationWeb.Run.Page`: `read/2`, `loads/0`, `steps/1`, `lane/1`, `record/3`, `panel/1`, `made/1`, `path/2` | other pages that draw a run's steps |
| Answering from the run | `Run.Page.answer/2` (`MayAnswer.may?/2`, `Decisions.People.may_answer/2`), `CardClasses.fetch/1`'s `confirm/0`, `MishkaAutomation.answer_wait/3` | Track D's card fields and checks, used as they are |
| What the run made | a step's output `"made" => [%{"text" => …, "detail" => …}]` | the finished and sandbox panels list them |
| Record tabs | `MishkaAutomation.Plugins.RunPage` (`log` 10, `io` 20, `config` 30) | a plugin's tab gets `record: %{run:, step:, definition:, log:, config_note:, all:}` |
| Address of a run on a step | `Run.Page.path(run_id, %{"step" => id, "tab" => "log"})` | the builder's "Open the log" |

## Engine follow-up (Track H's note)

`engine/branches.ex` reads `Defaults.get(state.run.site_id)` for the group rules and the branch
limit, and a site's "Items in one loop" holds as a limit at run time (`site_items/2`): lowering it
holds a run already going, even one whose group took the old value at publish.

## Chrome walk (port 4018, `mishka_cms_automation_wfb`, host worktree `../mishka_cms_wfb`)

As the dev master on `http://localhost.:4018` (the trailing dot keeps its cookie apart from the other
tracks' `localhost`/`127.0.0.1`) and as `automation_viewer@site-a.test` on `site-a.localhost.:4018`:
Run now on Workflows, then "Follow it" opened run #1, which moved step by step (spinning node, the
log growing, the timer panel) and turned to Finished well by itself; a failed http step (error box,
detail, Run again from this step asked, then run #7 with "Prepare the call" kept from before and
"Started again from #2"); a sandbox run (blue panel, "recorded, not done", the would-be request in
What it handed on); a waiting card answered with Approve (Finished, asked a person) and Rejected
(refused without a reason, then kept); Stop with a reason ("You stopped it just now. … Why: …");
Follow the newest run moved to #9 with the chip, Stay on this run; a skipped step ("condition was
false"); a for-each's gate; the viewer saw no Stop, Run again or builder link. Screenshots
`scratchpad/screens/wfb-*.jpg`. Console: no page error (the live-reload frame echoes the server
log).

Found and fixed in the walk (`3cd8819`): a delay drawn as "waits for a person", a stopped run's
waiting step, older attempts reading "Waits", a for-each's inner step drawn as skipped, "It took
0 ms", journal lines skipped when the record moved to a new step, builder links for a viewer.

## Checks

- `MIX_TEST_PARTITION=_wfb mix ci`.
- Tests: `test/mishka_automation/run_page_test.exs` (stop policy and who, start again from the
  failed step, newer runs, reads outside the project, a stopped lane),
  `test/mishka_automation_web/run_page_test.exs` (lane, pin by node and row with the tab kept,
  failed then restarted, Stop asks, live lines, not here, a plugin's tab and fact, the builder's
  link), `run_parts_test.exs` (`PagePartsCase`), the lowered items limit in
  `engine/branch_limits_test.exs`.

## Not done, or open

- [ ] "What each step did" is drawn from the page's one read, not a gervaz table on `StepRun`: the
      lane, the table and the record share the same rows and live refresh, which a second table
      read would double.
- [ ] Config shows the step's settings as names and values, not the step type's form read-only.
- [ ] `# core:` `Run.Parts.lane/1` (eight states, pill and meta line) beside
      `Components.lane/1` (five); the core has no stepper yet.
- [ ] Restarting writes Track X's "Sent back to {step}" line too (`resume_at/3`), and counts as one
      round against the loop cap.
- [ ] "Kept until" uses the site's journal days (`SiteLimits.journal_days/1`) until a workflow's
      own `keep_days` (Track C) is merged.
- [ ] A step inside a group shows its newest step run outside a branch; a branch list in the
      record is not built.
- [ ] Reconnect: LiveView mounts again and reads everything; `:after_seq` is used for every live
      burst and for Resume.
- [ ] Phone width was not shot: the shared Chrome window did not narrow (as in Tracks 0 and A).
- [ ] Engine, seen in the walk (Track X's): a run's first job sometimes runs twice under load
      (`:execution_busy`, "Round 2 starts in 10 seconds"), which writes "Run started" and "A card was
      sent" twice; the `:expire` job of a for-each's delay waits keeps failing ("must equal
      :waiting") after its run moved on; a rejected approval with no pipe ends the run as succeeded
      (Track D's open item), so the page says "Finished, asked a person".
- [ ] A risky or public card's question was proved by the code path D tests; no core step type
      makes such a card on a plain install.
- [ ] Hidden as AI: Cost tab, cost chip, cost and tokens in the running panel, budget bar, "Its
      checks", "What it read", Prompt box.
