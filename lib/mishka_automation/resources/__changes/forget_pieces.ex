# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ForgetPieces do
  @moduledoc """
  The body of an ended run's `:forget_pieces` job: reads the execution ids its step runs keep and
  deletes their Jido.Durable records (`MishkaAutomation.Engine.DurableCleanup`), then marks the run
  so the scheduler does not pick it again. A step run of a type that is harmless to repeat kept no
  Durable record (`MishkaAutomation.Engine.Piece.durable?/1`) and is passed over, unless it is a
  for-each chunk's step, which always runs as one (`MishkaAutomation.Engine.Chunks`).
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
        |> Enum.flat_map(&durable_ids/1)

      :ok = MishkaAutomation.Engine.DurableCleanup.delete(run, ids)
      Ash.Changeset.force_change_attribute(changeset, :pieces_forgotten_at, DateTime.utc_now())
    end)
  end

  defp durable_ids(%{type: type, execution_id: id, slices: slices}) do
    case String.ends_with?(id, ":chunk") or
           MishkaAutomation.Engine.Piece.durable?(%{"type" => type}) do
      true -> [id | for(n <- 1..slices//1, do: "#{id}:s#{n}")]
      false -> []
    end
  end
end
