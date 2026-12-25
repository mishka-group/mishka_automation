# 18. A subflow is started by the engine, with its wait, and woken by the child's end

Issue #12 (2026-12-11).

## Why

A workflow could hand work on to another only with "Send a signal", which starts the listeners and
goes on without them. A "Run another workflow" step (`flow.subflow`) must start one run of another
workflow, wait for it, and go on with how it ended. Three things had no place: which run started a
run, what wakes the waiting step, and how a step that starts a run stays safe when its job runs
twice.

## The decision

1. **The child keeps its parent.** `MishkaAutomation.Run` has `parent_run_id` (`belongs_to
   :parent_run`, `has_many :child_runs`), and the child says it was started by a workflow
   (`started_by_kind: :workflow`, `started_by_label` "Run #12"). The Run page links both ways, and the Control room's trace links a
   subflow wait to the child.
2. **The step asks; the engine starts.** The step type does nothing itself (`repeat: :ours`: its
   effect is a row the engine writes once by key): it answers `%{wait: %{subflow: %{workflow_id:, input:, depth:}}}`. The engine
   (`Engine.Walk`, `Engine.Subflow`) starts the child with `MishkaAutomation.start_run` and opens
   a `MishkaAutomation.Wait` of kind `:subflow` naming it (`child_run_id`) in one transaction under
   the site's start lock (`Fire.locked/2`), with the piece's key on the wait. A job that runs again
   finds the wait by that key and starts nothing; a crash before the commit wrote neither.
3. **The child's end answers the wait.** The Wait listens on `:run_ended` with `AshOban.Signals`
   delivery (`:child_ended`, read through `:open_of_child`). `:run_ended` also fires when a run
   only parks, so the read takes the wait only while the child's state is succeeded, failed or
   cancelled. The wait is answered with how the child ended, and `EmitWaitEnded` wakes the parent
   (or its branch) as after a person's answer. A child that ends before its parent has parked makes
   the parent's wake fail; the delivery job is tried again by Oban, and the parent is parked by
   then.
4. **The child is the person's run.** It is started as the person the parent acts as, so a
   workflow they may not run, or one that is not live, fails the step at once with the sentence of
   the start's own checks. It counts toward the workflow's and the site's runs at once like a
   trigger's run, and waits its turn (`held`) when they are full.
5. **One chain.** The child is one deeper (`signal_depth`) and the step refuses a depth over the
   site's "Workflows that start each other" (`Origin.limit/1`), so a workflow that runs itself, or
   two that run each other, stop.

## Amendment, 2026-12-11

Two things the first version left open are closed:

1. **A child never outlives its parent.** `Run` listens on `:run_ended` a second time
   (`:stop_children`, `AshOban.Signals` delivery). When the run has ended (succeeded, failed,
   cancelled, its time limit included) every child still held, queued, running or waiting is
   stopped with the engine's `:cancel`, with a sentence; each stop emits `:run_ended` in turn, so
   the chain stops all the way down. A run that only parked stops nothing.
2. **A child that ends before its parent has parked wakes it by design**, not by Oban's retry.
   `:open_of_child` takes a wait only while its waiter (the run, or the branch) is parked, so the
   child's end finds nothing and fails nothing. The waiter, right after its park is written,
   answers its own open `:subflow` waits whose child has ended (`Engine.Subflow.wake_ended/3`,
   one read, only on a park) and queues its next job as its successor, since its own job still
   runs. Whichever comes first answers: `:child_ended` updates only an open wait
   (`filter(state == :open)`), so the second finds it answered (a stale record) and wakes
   nothing. No end is lost between the two: the delivery reads after the child's end is
   committed and the waiter's check reads after its park is committed, so whichever reads second
   sees both. Item 3's retry sentence above no longer holds.

## Amendment, 2026-12-25

The check of item 2 ran after the park was committed, so a server lost between the two left a run
that waited for ever for a child that had ended. It is now part of the transaction that parks
(ADR 0084): it holds the child's row, and queues the answer as a job of the wait's own trigger
(`Wait :child_ended`) instead of answering. That trigger looks each minute too, for a run left
behind before this change or by a lost signal.
