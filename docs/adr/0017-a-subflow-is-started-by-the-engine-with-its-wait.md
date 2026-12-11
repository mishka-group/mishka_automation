# 17. A subflow is started by the engine, with its wait, and woken by the child's end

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

## Not done

The parent's time limit ends its wait (the step fails); the child goes on. Stopping the parent does
not stop the child.
