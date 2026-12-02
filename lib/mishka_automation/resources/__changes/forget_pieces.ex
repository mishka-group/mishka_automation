# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ForgetPieces do
  @moduledoc """
  The body of an ended run's `:forget_pieces` job: reads the execution ids its step runs keep and
  deletes their Jido.Durable records (`MishkaAutomation.Engine.DurableCleanup`), then marks the run
  so the scheduler does not pick it again.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      run = changeset.data

      ids =
        MishkaAutomation.StepRun
        |> Ash.Query.for_read(:of_run, %{run_id: run.id},
          tenant: run.site_id,
          actor: context.actor,
          context: %{private: %{ash_oban?: true}}
        )
        |> Ash.read!()
        |> Enum.flat_map(
          &[&1.execution_id | for(n <- 1..&1.slices//1, do: "#{&1.execution_id}:s#{n}")]
        )

      :ok = MishkaAutomation.Engine.DurableCleanup.delete(run, ids)
      Ash.Changeset.force_change_attribute(changeset, :pieces_forgotten_at, DateTime.utc_now())
    end)
  end
end
