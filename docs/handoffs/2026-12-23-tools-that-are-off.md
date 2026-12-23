# What waits for a tool that is off, 2026-12-23

## Done (#348, ADR 0055)

- `Engine.Needs`: what a workflow and a step can't run without (`of_workflow/2`, `of_step/1`), what of it is
  missing (`missing/2`), the story a person reads (`said/3`). `Engine.Needs.Wake` lets go what is back,
  `Engine.Needs.Notice` tells the owner and writes the journal line, `Engine.Needs.Waiters` says who waits for one
  thing.
- `WaitReason` is the plugin contract (event `automation:wait_reasons`); `WaitReason.Tool` is the core's one.
  `OutsideShop.Warehouse` in `test/support/outside_shop` is another extension's.
- Rows: `needs` on versions, runs and waits, `waits_for` on workflows. Pages load
  `WorkflowNeeds.needs_shown/0` and a run's `needs_text`; `MishkaAutomationWeb.Needs` draws the story, and
  `Library.ToolNeeds` the tool's page.

## Done beside it (ADR 0057)

- An archive queues `:end_archived` for a minute later; `Workflow.Archived` stops the runs, two hundred a job. A
  cron of five minutes on the same trigger finds what a lost job left. `Validations.MayAnswer` refuses the
  cards at once.
- A test calls `MishkaAutomation.Test.Later.minute_later/1`, not the scheduler: while the job is scheduled, its
  uniqueness keeps a second one out.

- `Workflow.Unreadable`: a live version that no longer builds marks its workflow (`unreadable_since`,
  `unreadable_why`), tells the owner once and counts the other events (`unlogged`). Every event still tries, and a
  start that goes well takes the mark away, as a publish does.

## Gotchas

- Whoever adds a place that turns a tool off, or a reason of another kind, calls
  `Engine.Needs.changed/0` after the write. The five-minute job finds what nobody told, later.
- A test that turns a tool on again must `drain()` before it reads: the release is a job.
- `Engine.drain/1` counts a job that fails and does not say so. When something silently does not go on,
  call `Engine.Needs.Wake.run/0` yourself.
- A tool that never runs holds a start; the same tool met by a run under way **stops** the run there when a
  "Never allowed" rule blocks it, and **waits** for each other reason.
- `waits_for` on a workflow is what its owner was told of, not what is missing now: pages ask `missing/2`.
- Tests that need the pieces import `MishkaAutomation.Test.NeededTool`.
