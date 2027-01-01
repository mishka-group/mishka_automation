# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.DropBudgets do
  @moduledoc """
  Deletes the budgets set for a project with the project, in its delete's own transaction. A budget
  names what it is for by an id with no reference (`scope_id`), so the database leaves it. Each goes
  through `MishkaAutomation.Budget :remove`, which closes the card that asks for its cap.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Budget

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &dropped/1)

  defp dropped(%{data: %{id: id, site_id: site_id}} = changeset) do
    Budget
    |> Ash.Query.filter(scope == :project and scope_id == ^id)
    |> Ash.bulk_destroy(:remove, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:stream],
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> changeset
      %Ash.BulkResult{errors: errors} -> Changeset.add_error(changeset, errors)
    end
  end
end
