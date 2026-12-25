# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutOwner do
  @moduledoc """
  The owner a workflow is given (`owner_id`): a new one in place of the person who makes it, a
  kept one in place of the owner it has. The owner hears about its failures and may change it, so
  they must hold a role in its project, or hold all of Automation on its site, which stands for
  every role; anyone else is refused. A master, one looking at a single site too, manages every
  site's workflows and may give it to anyone of its site or to a master.

  The Settings tab sends the owner with every save. One who already owns the workflow stays
  without a question while its project stays, whoever saves it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  import Ash.Expr, only: [expr: 1]

  alias Ash.Changeset
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaCmsCore.Accounts.{AdminSite, User}

  @impl true
  def change(changeset, _opts, context) do
    owner_id = Changeset.get_argument(changeset, :owner_id)

    case is_nil(owner_id) or stays?(changeset, owner_id) do
      true -> changeset
      false -> owned(changeset, &owner(&1, owner_id, context.actor))
    end
  end

  defp stays?(%{action_type: :update, data: %{owner_id: owner_id}} = changeset, owner_id),
    do: not Changeset.changing_attribute?(changeset, :project_id)

  defp stays?(_changeset, _owner_id), do: false

  defp owned(changeset, put) do
    changeset
    |> Helpers.foreseen(put)
    |> Changeset.before_action(put)
  end

  defp owner(changeset, owner_id, actor) do
    case owner_id == (actor && actor.id) or member?(changeset, owner_id) or
           may_own?(owner_id, actor, changeset.tenant) do
      true ->
        Changeset.force_change_attribute(changeset, :owner_id, owner_id)

      false ->
        Changeset.add_error(changeset,
          field: :owner_id,
          message: gettext("The owner must hold a role in the project.")
        )
    end
  end

  defp member?(changeset, owner_id) do
    project_id = Changeset.get_attribute(changeset, :project_id)

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(project_id == ^project_id and user_id == ^owner_id)
    |> Ash.exists?(tenant: changeset.tenant, authorize?: false)
  end

  defp may_own?(owner_id, actor, site_id) do
    User
    |> Ash.Query.filter(id == ^owner_id and ^reach(AdminSite.master?(actor), site_id))
    |> Ash.exists?(authorize?: false)
  end

  defp reach(true, site_id), do: expr(site_id == ^site_id or is_nil(site_id))

  defp reach(false, site_id) do
    holds_all = Audience.holds(Audience.row_person(), Audience.reads_all_name())
    expr(site_id == ^site_id and ^holds_all)
  end
end
