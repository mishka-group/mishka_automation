# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.GiveRolesBack do
  @moduledoc """
  What `MishkaAutomation.Removal`'s `:give_back` does, inside its transaction: each role the
  removal kept is given again (`MishkaAutomation.ProjectMember`), but in a project that is gone or
  where the person holds a role again, and each workflow that was handed over and still belongs to
  someone else comes back to the person. The removal is closed (`given_back_at`); a removal given
  back already is refused.

  The inner writes run with no policy check: the removal's own policies decided who may do it.
  One read of the projects still there, one bulk create of the roles and one bulk update of the
  workflows.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Project, ProjectMember, Workflow}

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn changeset ->
      removal = changeset.data

      case removal.given_back_at do
        nil ->
          give_roles(removal, changeset.tenant)
          give_workflows(removal, changeset.tenant)
          Changeset.force_change_attribute(changeset, :given_back_at, DateTime.utc_now())

        _given ->
          Changeset.add_error(changeset,
            field: :given_back_at,
            message: gettext("The roles are given back already.")
          )
      end
    end)
  end

  defp give_roles(%{roles: []}, _site_id), do: :ok

  defp give_roles(removal, site_id) do
    user_id = removal.user_id
    wanted = Enum.map(removal.roles, & &1["project_id"])

    there =
      Project
      |> Ash.Query.filter(id in ^wanted and not exists(members, user_id == ^user_id))
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> MapSet.new(& &1.id)

    inputs =
      for role <- removal.roles, MapSet.member?(there, role["project_id"]) do
        %{
          project_id: role["project_id"],
          user_id: user_id,
          role: String.to_existing_atom(role["role"]),
          may_answer: role["may_answer"] != false
        }
      end

    Ash.bulk_create!(inputs, ProjectMember, :add,
      tenant: site_id,
      authorize?: false,
      notify?: true,
      return_errors?: true,
      stop_on_error?: true
    )

    :ok
  end

  defp give_workflows(%{handed: []}, _site_id), do: :ok

  defp give_workflows(removal, site_id) do
    ids = removal.handed
    user_id = removal.user_id

    Workflow
    |> Ash.Query.filter(id in ^ids and owner_id != ^user_id)
    |> Ash.bulk_update!(:hand_over, %{owner_id: user_id},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :stream],
      notify?: true
    )

    :ok
  end
end
