# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.RemoveRoles do
  @moduledoc """
  What `MishkaAutomation.Removal`'s `:remove` does, inside its transaction: it refuses the owner
  of the site (a holder of all of Automation), the remover themselves and a person removed
  already; then it keeps the person's roles in the site's projects and takes them away
  (`MishkaAutomation.ProjectMember`), and hands each workflow the person owns to the first
  publisher of its project, or to the remover when the project has none
  (`MishkaAutomation.Workflow`'s `:hand_over`).

  The inner writes run with no policy check: the removal's own policies decided who may do it.
  Three reads (the person, their open removal, their roles), one bulk delete, and for the
  workflows one read of them, one of the publishers and one update for each project.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{ProjectMember, Removal, Workflow}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def change(changeset, _opts, context) do
    Changeset.before_action(changeset, fn changeset ->
      user_id = Changeset.get_attribute(changeset, :user_id)
      actor = context.actor

      with :ok <- not_oneself(user_id, actor),
           :ok <- not_owner(user_id),
           :ok <- not_removed(user_id, changeset.tenant) do
        roles = take_roles(user_id, changeset.tenant)
        handed = hand_over(user_id, changeset.tenant, actor)

        changeset
        |> Changeset.force_change_attribute(:roles, roles)
        |> Changeset.force_change_attribute(:handed, handed)
      else
        {:error, message} -> Changeset.add_error(changeset, field: :user_id, message: message)
      end
    end)
  end

  defp not_oneself(id, %{id: id}), do: {:error, gettext("You cannot remove yourself.")}
  defp not_oneself(_user_id, _actor), do: :ok

  defp not_owner(user_id) do
    case Ash.get(MishkaCmsCore.Accounts.User, user_id,
           load: [permissions: [:name]],
           authorize?: false,
           tenant: nil
         ) do
      {:ok, user} ->
        if AccessPermissions.match?(user, %{}, permissions: @all),
          do: {:error, Removal.owner_text()},
          else: :ok

      _missing ->
        {:error, gettext("Person not found or not of your site.")}
    end
  end

  defp not_removed(user_id, site_id) do
    Removal
    |> Ash.Query.filter(user_id == ^user_id and is_nil(given_back_at))
    |> Ash.exists?(tenant: site_id, authorize?: false)
    |> case do
      true -> {:error, gettext("This person is removed already.")}
      false -> :ok
    end
  end

  defp take_roles(user_id, site_id) do
    members =
      ProjectMember
      |> Ash.Query.filter(user_id == ^user_id)
      |> Ash.read!(tenant: site_id, authorize?: false)

    case members do
      [] ->
        []

      members ->
        ids = Enum.map(members, & &1.id)

        ProjectMember
        |> Ash.Query.filter(id in ^ids)
        |> Ash.bulk_destroy!(:remove, %{},
          tenant: site_id,
          authorize?: false,
          strategy: [:atomic, :stream],
          notify?: true
        )

        Enum.map(
          members,
          &%{
            "project_id" => &1.project_id,
            "role" => to_string(&1.role),
            "may_answer" => &1.may_answer
          }
        )
    end
  end

  defp hand_over(user_id, site_id, actor) do
    owned =
      Workflow
      |> Ash.Query.filter(owner_id == ^user_id)
      |> Ash.Query.select([:id, :project_id])
      |> Ash.read!(tenant: site_id, authorize?: false)

    case owned do
      [] ->
        []

      owned ->
        publishers = publishers(Enum.map(owned, & &1.project_id), user_id, site_id)

        owned
        |> Enum.group_by(&Map.get(publishers, &1.project_id, actor && actor.id))
        |> Enum.each(fn {owner_id, workflows} ->
          ids = Enum.map(workflows, & &1.id)

          Workflow
          |> Ash.Query.filter(id in ^ids)
          |> Ash.bulk_update!(:hand_over, %{owner_id: owner_id},
            tenant: site_id,
            authorize?: false,
            strategy: [:atomic, :stream],
            notify?: true
          )
        end)

        Enum.map(owned, & &1.id)
    end
  end

  # The first publisher of each project, the person who leaves left out.
  defp publishers(project_ids, user_id, site_id) do
    ProjectMember
    |> Ash.Query.filter(
      project_id in ^Enum.uniq(project_ids) and role == :publisher and user_id != ^user_id
    )
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.reverse()
    |> Map.new(&{&1.project_id, &1.user_id})
  end
end
