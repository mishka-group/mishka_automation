# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.DurableCleanup do
  @moduledoc """
  Deletes the `Jido.Durable` records of a run's pieces once the run has ended (ADR 0005, 0006).
  Jido deletes these itself when it hosts the work (an Agent); when the application hosts it, as
  Automation does, the application must, through Jido's public `Jido.Durable.delete/2`. Nothing
  starts a piece of an ended run, so no id is asked for again; after the delete, starting the same
  id would run its step again.

  A piece is done when Jido deletes it or already has none (`{:error, :not_found}`, a second
  delete). One Jido keeps is left for the next sweep: another job holds it
  (`:execution_busy`), or its storage failed, which Jido asks to retry with the same id. One that
  has not finished (`:not_finished`: its job was ended with a stopped run, or its node went down) is
  finished first, with its run marked as ended (`MishkaAutomation.Engine.Actor.ended/2`), so its step
  does nothing, and then deleted; what Jido still cannot finish is left. `delete/2` then answers
  `{:later, count}` and logs one warning for the run, so
  `MishkaAutomation.Resources.Changes.ForgetPieces` leaves the run unmarked and the `:forget_pieces`
  scheduler tries it again.

  ## Telemetry

  `[:mishka_cms, :automation_durable, :deleted]` once per run, with `:site_id` and `:run_id`;
  measurements `:pieces` (how many executions are gone) and `:left` (how many wait for the next
  sweep).
  """

  require Logger

  alias MishkaAutomation.Engine
  alias MishkaAutomation.Engine.Actor

  @doc """
  Deletes the Durable records of `execution_ids` (the `execution_id` of each step run): `:ok` when
  none is left, `{:later, count}` when Jido kept `count` of them for now.
  """
  @spec delete(MishkaAutomation.Run.t(), [String.t()]) :: :ok | {:later, pos_integer()}
  def delete(run, execution_ids) do
    :ok = Engine.ensure_started()
    instance = Engine.instance()
    left = Enum.count(execution_ids, &(not gone?(instance, run.id, &1)))

    :telemetry.execute(
      [:mishka_cms, :automation_durable, :deleted],
      %{pieces: length(execution_ids) - left, left: left},
      %{site_id: run.site_id, run_id: run.id}
    )

    later(run, left)
  end

  @doc "The execution ids of the Durable records a step run left: none for a step that keeps none."
  @spec ids(MishkaAutomation.StepRun.t()) :: [String.t()]
  def ids(%{type: type, execution_id: id, slices: slices}) do
    case String.ends_with?(id, ":chunk") or Engine.Piece.durable?(%{"type" => type}) do
      true -> [id | for(n <- 1..slices//1, do: "#{id}:s#{n}")]
      false -> []
    end
  end

  defp gone?(instance, run_id, id) do
    {:ok, ref} = Jido.Durable.ref(instance, id)

    with {:error, :not_finished} <- Jido.Durable.delete(instance, ref),
         {:ok, _finished} <-
           Actor.ended(run_id, fn -> Jido.Durable.resume(instance, ref) end) do
      Jido.Durable.delete(instance, ref)
    end
    |> done?()
  end

  defp done?(:ok), do: true
  defp done?({:error, :not_found}), do: true
  defp done?({:error, _kept}), do: false

  defp later(_run, 0), do: :ok

  defp later(run, left) do
    Logger.warning(
      "Run #{run.id}: #{left} of its Jido.Durable records are kept for now (busy or not finished); the next sweep deletes them"
    )

    {:later, left}
  end
end
