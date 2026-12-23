# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutOwner do
  @moduledoc """
  The owner a new workflow is given (`owner_id`), in place of the person who makes it. The owner
  hears about its failures and may change it, so they must hold a role in its project; anyone
  else is refused. A master, who manages every site's workflows, may give it to anyone of its site
  or to a master.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Helpers

  @impl true
  def change(changeset, _opts, context) do
    case Changeset.get_argument(changeset, :owner_id) do
      nil -> changeset
      owner_id -> owned(changeset, &owner(&1, owner_id, context))
    end
  end

  defp owned(changeset, put) do
    changeset
    |> Helpers.foreseen(put)
    |> Changeset.before_action(put)
  end

  defp owner(changeset, owner_id, context) do
    project_id = Changeset.get_attribute(changeset, :project_id)

    member? =
      MishkaAutomation.ProjectMember
      |> Ash.Query.filter(project_id == ^project_id and user_id == ^owner_id)
      |> Ash.exists?(tenant: changeset.tenant, authorize?: false)

    case member? or owner_id == (context.actor && context.actor.id) or
           master_gives?(context.actor, owner_id, changeset.tenant) do
      true ->
        Changeset.force_change_attribute(changeset, :owner_id, owner_id)

      false ->
        Changeset.add_error(changeset,
          field: :owner_id,
          message: gettext("The owner must hold a role in the project.")
        )
    end
  end

  defp master_gives?(%{site_id: nil, id: id}, owner_id, tenant) when is_binary(id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id == ^owner_id and (site_id == ^tenant or is_nil(site_id)))
    |> Ash.exists?(authorize?: false)
  end

  defp master_gives?(_actor, _owner_id, _tenant), do: false
end
