# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BulkGoOn do
  @moduledoc """
  A stopped bulk work works on (`MishkaAutomation.BulkWork`'s `:go_on`): in one transaction the rows
  its stop came before wait again, in their old places, `left` counts only the ones it left for a
  reason of their own, and its job is queued. It is refused for a work its stop left nothing of.

  The job that was at a row when the work was stopped may still be running. It changes nothing
  twice, as a row is marked only while it waits (`MishkaAutomation.Bulk.Walk`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.BulkRow

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.before_action(&count/1)
    |> Changeset.after_action(fn _changeset, work ->
      %Ash.BulkResult{status: :success} =
        work
        |> rows()
        |> Ash.bulk_update(:wait_again, %{},
          context: @engine,
          strategy: [:atomic],
          return_errors?: true
        )

      AshOban.run_trigger(work, :go, tenant: work.site_id)
      {:ok, work}
    end)
  end

  defp count(%{data: work} = changeset) do
    case work |> rows() |> Ash.count!(context: @engine) do
      0 ->
        Changeset.add_error(changeset,
          field: :state,
          message: gettext("Every workflow of it had its turn. There is nothing to go on with.")
        )

      not_reached ->
        Changeset.force_change_attribute(changeset, :left, work.left - not_reached)
    end
  end

  defp rows(work), do: Ash.Query.filter(BulkRow, work_id == ^work.id and state == :not_reached)
end
