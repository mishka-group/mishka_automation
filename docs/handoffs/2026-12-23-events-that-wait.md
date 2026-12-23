# Events and calls that come faster than a workflow starts, 2026-12-23

## Done

- **A start over its minute waits** (#343, ADR 0050). `Triggers.Waiting` holds the limits, the job, the
  sweep and what the owner hears; `Triggers.TurnedAway` is a node's memory of what it turned away and
  its counts; `StartCount` is the row; `Actions.ReleaseHeld` lets held runs begin. New on a run:
  `started_at` (when its first step was queued), which the minute is counted by.
- **A trigger gathers its events** (#344, ADR 0052): "Gather events" on an event or a webhook trigger.
  `GatheredEvent` is the row, `Triggers.Gather` hears, limits and gathers, `Actions.Fire.gather/2` starts the
  run under the start lock, `Trigger :gather` is the job. A run keeps how many it holds (`gathered`), and its
  page lists them (`GatheredItem`).
- **Run again sends what the run had** (`Helpers.RunStart`): a number stays a number.

## Gotchas

- `Engine.drain(scheduled: true)` never ends while starts wait for their minute: the job puts itself
  again. Move `started_at` back and run the one job by hand, as `triggers/waiting_test.exs` does.
- Counts live in ETS for five seconds: a test calls `TurnedAway.flush/0`, and clears the table as it ends.
- A run of a person or of a "Run another workflow" step is not bound by the minute (`Waiting.by_hand/0`),
  so a race test of the minute needs a webhook trigger, not the manual one.
- What a node remembers of the inboxes is an ETS table (`Gather.table/0`): a test that gathers clears it.
- `Gather.drain/2` starts less than a full run only with its first run: what is left waits for the next job.
- A run made only to be cancelled with its events carries `given_up` in its `automation_trigger` context, so a
  paused or archived workflow does not refuse it (`Changes.StartRun`).
- An upsert of Ash writes only the fields that change: an empty value needs its own `set_attribute`.
- An action of an AshOban trigger needs its place in the resource's own first bypass; one in a
  fragment comes after `policy always()` and forbids the job.
- The full flood: `mix test test/mishka_automation_web/triggers/flood_test.exs --include scale`.
- An event its trigger's "Only when" does not hold for is counted (`unmatched`) by the node, so the
  card can say that it came: one upsert for a trigger and a minute every five seconds.
