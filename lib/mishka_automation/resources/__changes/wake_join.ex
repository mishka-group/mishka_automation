# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.WakeJoin do
  @moduledoc """
  A gate that closed as succeeded or failed is a wait that ended: it emits `:wait_ended`
  (`MishkaAutomation.Engine.Signals`) for its run's join step, with the gate's id as the payload, so
  `MishkaAutomation.Run :wake` puts the run back on its queue, the same contract a timer or a
  person's answer uses; a gate a branch opened wakes that branch instead (`:inner_gate_closed`).
  A gate closed as cancelled wakes nothing.

  ## Telemetry

  `[:mishka_cms, :automation_gate, :closed]` once the gate closed, with `:site_id`, `:run_id`,
  `:gate_id` and `:closed_as`; measurements `:total`, `:ok`, `:refused` and `:failed`.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Signals

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, gate ->
      with :ok <- wake(gate, changeset) do
        :telemetry.execute(
          [:mishka_cms, :automation_gate, :closed],
          %{
            total: gate.branches_total,
            ok: gate.branches_ok,
            refused: gate.branches_refused,
            failed: gate.branches_failed
          },
          %{
            site_id: gate.site_id,
            run_id: gate.run_id,
            gate_id: gate.id,
            closed_as: gate.closed_as
          }
        )

        {:ok, gate}
      end
    end)
  end

  defp wake(%{closed_as: :cancelled}, _changeset), do: :ok

  defp wake(%{branch_id: branch_id} = gate, changeset) when is_binary(branch_id) do
    Ash.Signals.emit(changeset, Signals, :inner_gate_closed, %{
      branch_id: branch_id,
      step_id: gate.join_step_id,
      visit: gate.visit,
      payload: %{"gate_id" => gate.id}
    })
  end

  defp wake(gate, changeset) do
    Ash.Signals.emit(changeset, Signals, :wait_ended, %{
      run_id: gate.run_id,
      step_id: gate.join_step_id,
      visit: gate.visit,
      payload: %{"gate_id" => gate.id}
    })
  end
end
