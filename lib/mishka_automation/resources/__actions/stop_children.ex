# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.StopChildren do
  @moduledoc """
  `MishkaAutomation.Run`'s `:stop_children` (a run ended, `:run_ended`, delivered by
  `AshOban.Signals` after commit): when the run has ended (succeeded, failed, cancelled, its time
  limit included), every run its "Run another workflow" steps started (`parent_run_id`) that is
  still held, queued, running or waiting is stopped with the engine's `:cancel`, with a sentence.
  A child never outlives its parent. Each stop emits `:run_ended` in turn, so the chain is stopped
  all the way down. A run that only parked (it waits too) stops nothing.

  One read of the children going, by the partial index on `parent_run_id`, only for a run that
  ended; then one `:cancel` for each. A child that ended on its own in between is left as it is.

  ## Telemetry

  `[:mishka_cms, :automation_subflow, :stopped]` for each child stopped, with `:site_id`,
  `:run_id` (the parent) and `:child_run_id`.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.Run

  @going [:held, :queued, :running, :waiting]
  @ended [:succeeded, :failed, :cancelled, :skipped]
  @stopped [:mishka_cms, :automation_subflow, :stopped]

  @doc "The event sent for each child run stopped with its parent."
  @spec stopped_event() :: [atom()]
  def stopped_event, do: @stopped

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{signal: %{run_id: run_id}}, tenant: site_id}, _opts, _context)
      when is_binary(run_id) and is_binary(site_id),
      do: stop(run_id, site_id)

  def run(_input, _opts, _context), do: :ok

  defp stop(parent_id, site_id) do
    reason = gettext("The run that started it ended, so it was stopped too.")

    Run
    |> Ash.Query.filter(
      parent_run_id == ^parent_id and state in ^@going and parent_run.state in ^@ended
    )
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.each(fn child ->
      child
      |> Ash.Changeset.for_update(:cancel, %{reason: reason},
        tenant: site_id,
        authorize?: false
      )
      |> Ash.update()
      |> stopped(parent_id, site_id)
    end)
  end

  defp stopped({:ok, child}, parent_id, site_id),
    do:
      :telemetry.execute(@stopped, %{}, %{
        site_id: site_id,
        run_id: parent_id,
        child_run_id: child.id
      })

  # The child ended on its own between the read and its stop: `:cancel` refuses a run that ended,
  # and there is nothing left to stop.
  defp stopped({:error, error}, parent_id, _site_id),
    do:
      Logger.info(
        "Automation did not stop a child of the run #{parent_id}: " <> Raised.kinds(error)
      )
end
