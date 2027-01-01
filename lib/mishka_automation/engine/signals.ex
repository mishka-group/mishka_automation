# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Signals do
  @moduledoc """
  What the engine's resources tell each other, as Ash signals (hard rule 23,
  `docs/agents/ash.md`): the resource that acts emits, the one that reacts listens, and neither
  depends on the other, only on this contract.

    * `:wait_ended`: a `MishkaAutomation.Wait` of a run ended (a person answered, or its time
      came), or a gate closed (`MishkaAutomation.StepRun :close_gate`, the payload names the
      gate). `MishkaAutomation.Run` listens with `:wake`, inline, in the emitter's own
      transaction: a run that refuses to wake rolls the emitter back.
    * `:branch_wait_ended`: a `MishkaAutomation.Wait` opened inside a branch ended.
      `MishkaAutomation.Branch` listens with `:wake`, inline: a branch the gate already skipped
      refuses, and the answer rolls back. `:wait_ended` never carries a branch's wait, so a run
      is never woken by one.
    * `:run_cancelled`: a `MishkaAutomation.Run` was cancelled. `MishkaAutomation.Wait` closes the
      run's open waits with `:close`, inline, and the step its cursor works on is stopped with
      `MishkaAutomation.StepRun :stop`, inline; `MishkaAutomation.StepRun :cancel_gate` closes its
      open gates as cancelled after commit (`AshOban.Signals`), which skips their branches, and
      `MishkaAutomation.Run :end_work` ends the jobs that still work on it, after commit too.
    * `:run_ended`: a `MishkaAutomation.Run` finished, failed, was cancelled or now waits (a
      waiting run holds no place in its site's "Runs at once"). The oldest held
      runs of its site start while their workflow and the site have free slots
      (`MishkaAutomation.Run :release_held`), after commit (`AshOban.Signals`), under the site's
      start lock. Its workflow drops one level when its last runs failed in a row as often as its
      rule says (`MishkaAutomation.Workflow :drop_after_failures`), after commit too.
    * `:check_held`: a check held a live step, which now waits for a person (`MishkaAutomation.Engine.StepChecks`;
      emitted by the wait that asks, `MishkaAutomation.Wait :open`). Its workflow drops one level when that went
      on for as many runs in a row as its rule says (`MishkaAutomation.Workflow :drop_after_checks`), after
      commit.
    * `:inner_gate_closed`: a gate a branch opened (a group inside a group) closed.
      `MishkaAutomation.Branch :wake` listens on `:waiting_one`, inline: a parent the gate above
      already skipped matches no row, and the inner gate still closes truthfully.
    * `:branch_ended`: a `MishkaAutomation.Branch` ended, with how many of its items succeeded
      and failed. Its gate counts them with `MishkaAutomation.StepRun :count_branch`, inline,
      under the gate's row lock the branch took first.
    * `:slot_freed`: a branch ended and its gate stays open. The next `pending` branch of the
      gate's window starts (`MishkaAutomation.Branch :release`), inline.
    * `:gate_closed`: a gate's rule was met, or its run was cancelled. Its open branches are
      skipped (`MishkaAutomation.Branch :skip`) and their open step runs too
      (`MishkaAutomation.StepRun :skip`), inline; their open waits close after commit
      (`MishkaAutomation.Wait :close`, `AshOban.Signals`).
    * `:level_changed`: a `MishkaAutomation.Workflow` was made at a level, its level was raised,
      lowered or dropped by itself, a request to raise it was refused (a level card answered
      with a refusal, `MishkaAutomation.Wait`), the answer to such a request was taken back, or a
      request closed by itself (`closed`: its workflow moved, `expired`: nobody answered it in
      time), or its own rule was set (`rule`: no level changed). `MishkaAutomation.LevelChange :record` keeps it as an entry of the ledger, inline.
    * `:workflow_moved`: a `MishkaAutomation.Workflow`'s level changed (raised, lowered, dropped
      by itself, a raise taken back), or it was paused or archived. `MishkaAutomation.Wait`
      closes its open request to go up when the request no longer fits (asked from another level,
      or the workflow is paused or archived) with `:close_level_request`, inline, which writes
      the ledger's `closed` entry.
    * `:connection_changed`: a `MishkaAutomation.Connection` was added, tested, paused, resumed or
      removed, or its secret or its settings changed
      (`MishkaAutomation.Resources.Changes.ConnectionHistory`). `MishkaAutomation.ConnectionChange
      :record` keeps it as an entry of the connection's history, inline.

  The engine's lock order is gate, then branch rows, then the run (ADR 0005). A listener that
  would take them the other way round runs after commit (`delivery: {AshOban.Signals, queue:
  :automation}`, a job that retries); the emitters do not change. Every emitted signal fires
  `[:ash, :signal, :emitted]`.

  Another extension never listens here: it extends Automation through mishka_installer events
  (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`).
  """

  use Ash.Signals

  signals do
    signal :wait_ended do
      description "A wait ended, or a gate closed; its run goes on with the answer for its step."
      argument :run_id, :uuid, allow_nil?: false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false
      argument :payload, :map, description: "What the step is handed; nil before a retry."
    end

    signal :run_cancelled do
      description "A run was cancelled; its open waits close and its open gates close."
      argument :run_id, :uuid, allow_nil?: false
    end

    signal :run_ended do
      description "A run finished, failed, was cancelled or now waits; a held run of its site may start."
      argument :run_id, :uuid, allow_nil?: false
      argument :workflow_id, :uuid, allow_nil?: false
    end

    signal :check_held do
      description "A check held a live step; a person is asked whether the run goes on."
      argument :workflow_id, :uuid, allow_nil?: false
    end

    signal :branch_wait_ended do
      description "A wait of a branch ended; the branch goes on with the answer for its step."
      argument :branch_id, :uuid, allow_nil?: false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false
      argument :payload, :map, description: "What the step is handed; nil before a retry."
    end

    signal :inner_gate_closed do
      description "A gate a branch opened closed; that branch goes on at its join."
      argument :branch_id, :uuid, allow_nil?: false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false
      argument :payload, :map
    end

    signal :branch_ended do
      description "A branch ended; its gate counts its items."
      argument :gate_id, :uuid, allow_nil?: false
      argument :ok, :integer, allow_nil?: false
      argument :refused, :integer, allow_nil?: false, default: 0
      argument :failed, :integer, allow_nil?: false
    end

    signal :slot_freed do
      description "A branch ended and its gate stays open; the next pending branch starts."
      argument :gate_id, :uuid, allow_nil?: false
    end

    signal :gate_closed do
      description "A gate closed; the branches still open are skipped."
      argument :gate_id, :uuid, allow_nil?: false

      argument :closed_as, :atom,
        description: "How it closed: `cancelled` when it was stopped, not decided."
    end

    # Track C
    signal :level_changed do
      description "A workflow was made at a level, its level or its own rule changed, or a raise was refused; its ledger keeps it."
      argument :workflow_id, :uuid, allow_nil?: false
      argument :workflow_name, :string, description: "Its name then, which its history keeps."
      argument :level, :integer, allow_nil?: false
      argument :from, :integer, description: "The level before; nil when it was made."
      argument :reason, :string
      argument :by_id, :uuid, description: "Who changed it; nil when nobody did."

      argument :kind, :atom,
        default: :created,
        constraints: [
          one_of: [:created, :raised, :dropped, :refused, :undone, :closed, :expired, :rule]
        ],
        description: "What happened: made at a level unless an emitter says otherwise."

      argument :evidence, :map, description: "The evidence on record at that moment."
      argument :until, :utc_datetime_usec, description: "When a raise ends."

      argument :anyway, :string,
        description: "Why a raise went ahead with a line of its gate missing; nil when none was."
    end

    signal :workflow_moved do
      description "A workflow's level changed, or it was paused or archived; its open request to go up closes when it no longer fits."
      argument :workflow_id, :uuid, allow_nil?: false
      argument :level, :integer, allow_nil?: false, description: "Its level from then on."
      argument :state, :atom, allow_nil?: false, description: "Its state from then on."
    end

    signal :connection_changed do
      description "Something happened to a connection; its history keeps it, never its secret."
      argument :connection_id, :uuid, allow_nil?: false
      argument :name, :string, allow_nil?: false, description: "Its name at that moment."

      argument :kind, :atom,
        allow_nil?: false,
        constraints: [
          one_of: [
            :added,
            :secret_replaced,
            :changed,
            :tested,
            :paused,
            :resumed,
            :trusted,
            :untrusted,
            :removed
          ]
        ]

      argument :reason, :string, description: "Why, in the words of the person who did it."

      argument :outcome, :atom,
        constraints: [one_of: [:answered, :refused, :failed]],
        description: "How a test ended."

      argument :by_id, :uuid, description: "Who did it; nil when nobody did."
    end
  end
end
