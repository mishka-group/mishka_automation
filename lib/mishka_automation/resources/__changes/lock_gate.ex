# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LockGate do
  @moduledoc """
  The first thing a branch's end does, before it writes its own row: it takes its gate's row lock
  (`FOR NO KEY UPDATE`, through `MishkaAutomation.StepRun :gate`), held until its transaction
  ends. The engine's lock order is gate, then branch rows, then the run (ADR 0005): a closing
  gate skips its open branches while it holds the gate, so a finisher that held its own branch
  row while it waited for the gate would deadlock with it. A gate that no longer exists locks
  nothing, and the finish goes on to be refused or counted by nobody.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      MishkaAutomation.StepRun
      |> Ash.Query.for_read(:gate, %{id: changeset.data.gate_id},
        tenant: changeset.tenant,
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.Query.lock("FOR NO KEY UPDATE")
      |> Ash.read_one!()

      changeset
    end)
  end
end
