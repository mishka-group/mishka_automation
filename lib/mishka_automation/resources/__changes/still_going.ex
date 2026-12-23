# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StillGoing do
  @moduledoc """
  What a cursor opens as it comes to wait (a `MishkaAutomation.Wait`, a gate with its branches) is
  written only while the cursor goes: the run has not ended, and a branch's still runs. The row it
  asks is locked (`FOR SHARE`) until the write commits, so a stop or a closing gate in the same
  moment comes wholly before it, and nothing is opened, or wholly after, and finds it and closes it.
  One read, only for a cursor that comes to wait, and a read of the row: `Ash.exists?/2` drops the
  lock. Refused, it answers the stale record every guarded write of the engine answers
  (`MishkaAutomation.Engine.Helpers.moved/1`).
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Error.Changes.StaleRecord
  alias MishkaAutomation.{Branch, Run}

  @going [:queued, :running, :waiting]

  @impl true
  def change(changeset, _opts, _context), do: Ash.Changeset.before_action(changeset, &going/1)

  defp going(changeset) do
    changeset
    |> cursor()
    |> Ash.Query.select([:id])
    |> Ash.Query.lock("FOR SHARE")
    |> Ash.read!(
      tenant: changeset.tenant,
      context: %{private: %{ash_oban?: true}}
    )
    |> case do
      [_going] -> changeset
      [] -> Ash.Changeset.add_error(changeset, stale(changeset))
    end
  end

  defp cursor(%{attributes: %{branch_id: id}}) when is_binary(id),
    do: Ash.Query.for_read(Branch, :live, %{id: id})

  defp cursor(%{attributes: %{run_id: id}}),
    do:
      Run |> Ash.Query.for_read(:engine_read) |> Ash.Query.filter(id == ^id and state in ^@going)

  defp stale(%{resource: resource}), do: StaleRecord.exception(resource: resource)
end
