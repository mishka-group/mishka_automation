# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.DropRuns do
  @moduledoc """
  Deletes a workflow's runs through `MishkaAutomation.Run`'s `:drop_with_workflow` just before
  the workflow's own `DELETE`, in the same transaction, so every open page hears each run go
  (`automation:run:destroyed` and `automation:run:<site_id>:destroyed`) once the delete is saved.
  The database's `on_delete: :delete` would remove them too, but it tells no one, and a Runs page
  open in another tab kept their rows (#164).

  One `DELETE ... RETURNING` of the runs' id, site and workflow, whatever their number; what each
  run owns (its steps, journal, waits, branches, effects) still goes with it in the database.
  """

  use Ash.Resource.Change

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      workflow = changeset.data

      result =
        MishkaAutomation.Run
        |> Ash.Query.filter(workflow_id == ^workflow.id)
        |> Ash.bulk_destroy!(:drop_with_workflow, %{},
          tenant: workflow.site_id,
          authorize?: false,
          strategy: :atomic,
          select: [:id, :site_id, :workflow_id],
          return_notifications?: true
        )

      {changeset, %{notifications: result.notifications || []}}
    end)
  end
end
