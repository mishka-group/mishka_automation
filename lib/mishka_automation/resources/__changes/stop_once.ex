# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StopOnce do
  @moduledoc """
  A stop (`MishkaAutomation.Run :cancel` and `:master_cancel`) ends a run that has not ended yet, and
  only such a run: the update writes only while it is held, queued, running or waiting, so of a stop
  and the run's own end in the same moment the database takes the first (ADR 0047). A stop that lost
  changes nothing and says so in a sentence, not with the data layer's stale record.

  It takes the run's open waits first, then the run: an answer to a card, a timer's end and a
  child's end write their wait and then wake the run, so a stop that held the run while it closed the
  waits would deadlock with one of them. One read a stop, by the waits' index on the run.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  require Ash.Query

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Resources.Changes.Helpers

  @going [:held, :queued, :running, :waiting]

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.filter(expr(state in ^@going))
    |> Helpers.foreseen(&ended/1)
    |> Changeset.before_action(&lock_waits/1)
    |> Helpers.told_late(&late/0)
  end

  defp ended(%{data: %{state: state}} = changeset) when state in @going, do: changeset
  defp ended(changeset), do: Changeset.add_error(changeset, late())

  defp lock_waits(%{data: run} = changeset) do
    MishkaAutomation.Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.Query.select([:id])
    |> Ash.Query.sort(:id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read!(tenant: run.site_id, authorize?: false)

    changeset
  end

  defp late,
    do:
      InvalidAttribute.exception(
        field: :state,
        message: gettext("This run had already ended, so nothing was stopped.")
      )
end
