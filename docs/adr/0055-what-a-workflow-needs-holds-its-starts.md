# 55. What a workflow needs holds its starts

2026-12-23. #348, beside ADR 0050 (the queue of starts).

## Why

A tool a live workflow calls is turned off, set to Never, blocked by a rule, or gone with its server. Its
starts went on: each did its first steps, then failed at the tool. Half the work was done, nothing was
tried again when the tool came back, and the owner read "This tool is off." once for every start.

## The decision

1. **A need is what every way from a start surely reaches** (`MishkaAutomation.Workflow.Ways.surely/2`).
   While one is missing, a new start waits. A tool on one way only holds nothing: the run goes on and
   waits at that step. So does a run that was under way when the tool was turned off.
2. **It is the queue of ADR 0050, not a second one.** A start waits as `held` with `held_for: :needs`,
   counts among the starts that may wait, goes on in order within the starts a minute, and ends after the
   hours a start may wait with the reason in its row.
3. **A step waits as a run waits for anything**: a `MishkaAutomation.Wait` with `purpose: :needs`. The
   steps before it are done and kept, a person's yes still holds, and the wait does not count against the
   run's time. Past the hours the step fails with the reason, and its error way is taken if it has one.
4. **Why something is missing is a plugin** (`MishkaAutomation.WaitReason`, event
   `automation:wait_reasons`): what a step needs, which of it a site does not give, and the story a person
   reads. The core has `tool`, and `connection` since ADR 0065. Another reason needs no change in the engine or on a page.
5. **One place says whether a tool runs**: `MishkaAutomation.StepType.ToolCall.stands/3`, for the step,
   the start and every page.
6. **A change wakes what waits, nothing polls.** Whoever changes a tool, a rule or a server says so
   (`MishkaAutomation.Engine.Needs.changed/0`); one job reads what waits and lets go what is back. The same job
   every five minutes is the net under a lost call.
7. **The version keeps its needs** when it is published, so a start reads them in the query it makes anyway.
8. **The owner is told once for each time the thing is missing**, and once when starts ended unrun.

## What a person meets

- **Publishing is refused** with a tool that is off or Never, since every run would wait. What is live
  stays live.
- **A start keeps the version it came with.** A new version without the tool starts at once; the ones that
  wait still need it. The page says so: stop one and run it again, on the live version.
- **Run now** says before the press that the run will wait, and for what. A sandbox run does not wait: it
  calls no tool.
- **Who waits for an answer is told at once** that the workflow can't run now (an answered webhook gets
  503): nothing is kept for a caller that left. It is counted.
- **A memory run is skipped** with the reason: it has no row to wait in.
- **An AI agent goes on without the tool**; its step's log says which one it did without, and why.

## A workflow another one runs (2026-12-25)

The reason `workflow` (`MishkaAutomation.WaitReason.Workflow`): the workflow a "Run another workflow" step runs is
archived, paused, never published or gone. Its caller waits, where the step failed before, and goes on when it is
published or on again. A publish is refused for the same, but not for a paused one, which was paused to come back.

## What still fails

- A rule about the values a tool is given, and what one person may not do: nobody knows them before the
  run.
- A tool the site never allows, met by a run under way: the rule stops it there and counts it, as before.
  It holds new starts.
- A tool that reads one person's own rows, in a version published before that was closed: no setting opens
  it to a run, so waiting would end nowhere.
- A card that ended because its outside server was removed.

## The cost, in numbers

- A start of a workflow with a tool step makes the same queries as one without.
- A change with nothing waiting: two reads, no write.
- A page: none while nothing is missing; then two reads for who did it and why, whatever the number of
  tools.

## Not chosen

- To pause the workflow by itself: its owner would have to turn it on again, and what came between is
  lost.
- To hold a start for a tool on one way only: the runs of the other ways would wait for nothing.
- A label for each reason in the engine: the next reason would be a change of the core.
