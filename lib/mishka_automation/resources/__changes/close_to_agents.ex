# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CloseToAgents do
  @moduledoc """
  Turns agents off (`MishkaCmsBuilder.AgentAccess`) for a workflow just before its own `DELETE`, in the
  same transaction, so its switch leaves the hub's "Open to agents" with it. The builder names a workflow
  only by its kind and id, so no reference in the database would. Open pages hear it once the delete is
  saved.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.AgentAccess

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.before_action(changeset, &close/1)

  defp close(%{data: %{id: id}} = changeset) do
    %{notifications: notifications} =
      AgentAccess
      |> Ash.Query.filter(section == :kind and kind == ^WorkflowKind.key() and document_id == ^id)
      |> Ash.bulk_destroy!(:master_turn_off, %{},
        authorize?: false,
        strategy: [:atomic, :stream],
        return_notifications?: true
      )

    {changeset, %{notifications: notifications || []}}
  end
end
