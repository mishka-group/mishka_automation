# 2026-12-23: a stopped run stays stopped (#319)

Read ADR 0047 first; it says why and what was left out.

## Done

- **The one place.** `Engine.Walk.settle/3` answers `{:ok, step_run}` or `:over`; each loop says what
  over means for it (`c:Walk.over/1`: `Advance` stops, `Branches` skips its branch).
- **The conditions.** `StepRun` `@still_going` (settle, slice), `Changes.RunningWhileGoing` (record),
  `Changes.StillGoing` (a wait, a gate), and the filters of `Run :advance`, `:progress`, `:fail`,
  `:wake` and `Branch :wake`.
- **The stop.** `Changes.StopOnce` on `:cancel` and `:master_cancel`; `:run_cancelled` stops the
  working step run at once and, after commit, `Run :end_work` ends its jobs.
- **The page.** `cut_at_work` on the run, for the sentence about an outside service.

## Tests

- `engine/stop_test.exs`: every ending of a step after the stop, a try left, a loop, a group, a chunk,
  a run started by a run, many runs, a node that goes down before and after.
- `engine/stop_race_test.exs`: the same moment, on real connections and real queues. Run it with
  `--repeat-until-failure 100` after a change of a lock or a filter, and with no other suite on
  the same database: it is not sandboxed and clears the permissions at its end.
- `ai/stop_test.exs`: a model call held while the run is stopped.
- `test/support/at_work.ex`: steps that work until the test ends them.

## Gotchas

- An engine write that finds its run over is a `StaleRecord`. Ask `Engine.Helpers.moved/1`.
- A test that writes a run's progress after its end must put it back first: `Test.Engine.going!/1`.
- `Oban.cancel_all_jobs/2` ends a process only when Oban's notifier reaches its node, as PubSub or
  Postgres does. Without it the step works on to its end, and its answer is refused all the same.
