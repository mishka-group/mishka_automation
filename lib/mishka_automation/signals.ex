# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Signals do
  @moduledoc """
  What the engine's resources tell each other, as Ash signals (hard rule 23,
  `docs/agents/ash.md`): the resource that acts emits, the one that reacts listens, and neither
  depends on the other, only on this contract.

    * `:wait_ended`: a `MishkaAutomation.Wait` ended (a person answered, or its time came).
      `MishkaAutomation.Run` listens with `:wake`, inline, in the wait's own transaction: a run that
      refuses to wake rolls the wait back.
    * `:run_cancelled`: a `MishkaAutomation.Run` was cancelled. `MishkaAutomation.Wait` closes the
      run's open waits with `:close`, inline.

  A listener that does slow work, or that an agent should hear later, takes another delivery
  (`delivery: {AshOban.Signals, queue: :automation}` runs it as a job after commit, with retries);
  the emitters do not change. Every emitted signal fires `[:ash, :signal, :emitted]`.

  Another extension never listens here: it extends Automation through mishka_installer events
  (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`).
  """

  use Ash.Signals

  signals do
    signal :wait_ended do
      description "A wait ended; its run goes on with the answer for its step."
      argument :run_id, :uuid, allow_nil?: false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false
      argument :payload, :map, description: "What the step is handed; nil before a retry."
    end

    signal :run_cancelled do
      description "A run was cancelled; its open waits close."
      argument :run_id, :uuid, allow_nil?: false
    end
  end
end
