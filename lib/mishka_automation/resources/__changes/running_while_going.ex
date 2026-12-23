# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.RunningWhileGoing do
  @moduledoc """
  The state a piece is recorded with (`MishkaAutomation.StepRun :record`): `running` while its run
  goes and, in a branch, while the branch runs, and `cancelled` once one of them ended. The insert
  itself asks, so a step costs no query for it and none starts after a stop
  (`MishkaAutomation.Engine.Walk`). An insert has no filter, and Ash lets no `exists` over a
  relationship into its values, so the two tables are named here.

  A step run that waited for the level's card is recorded again when the card let it run: the same
  row works now, so it leaves `waiting` for what the insert would have written, in the same
  statement, and drops the end its wait gave it. A row in any other state, or a gate's, keeps it.
  """

  use Ash.Resource.Change

  import Ash.Expr, only: [expr: 1]

  @impl true
  def change(changeset, _opts, _context) do
    run_id = Ash.Changeset.get_attribute(changeset, :run_id)
    branch_id = Ash.Changeset.get_attribute(changeset, :branch_id)

    changeset
    |> Ash.Changeset.atomic_set(:state, {:atomic, state(run_id, branch_id)})
    |> Ash.Changeset.atomic_update(
      :state,
      expr(if state == :waiting and branches_total == 0, do: upsert_conflict(:state), else: state)
    )
    |> Ash.Changeset.atomic_update(
      :finished_at,
      expr(if state == :waiting and branches_total == 0, do: nil, else: finished_at)
    )
  end

  defp state(run_id, nil),
    do:
      expr(
        fragment(
          "(CASE WHEN EXISTS (SELECT 1 FROM mishka_automation_runs r WHERE r.id = ?::uuid AND r.state IN ('queued', 'running', 'waiting')) THEN 'running' ELSE 'cancelled' END)",
          type(^run_id, :uuid)
        )
      )

  defp state(run_id, branch_id),
    do:
      expr(
        fragment(
          "(CASE WHEN EXISTS (SELECT 1 FROM mishka_automation_runs r JOIN mishka_automation_branches b ON b.run_id = r.id WHERE r.id = ?::uuid AND r.state IN ('queued', 'running', 'waiting') AND b.id = ?::uuid AND b.state = 'running') THEN 'running' ELSE 'cancelled' END)",
          type(^run_id, :uuid),
          type(^branch_id, :uuid)
        )
      )
end
