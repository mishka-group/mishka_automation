# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.Seeds do
  @moduledoc """
  Automation's part of a development site's seed (`MishkaAutomation.Plugins.Seed`): the role
  accounts a permission check is seen working with.

    * `automation_viewer@<site>.test` holds Automation's read areas
      (`admin:dashboard:automation:workflow`, `…:project`) and is a `viewer` of every project of
      the site: it sees the workflows and their runs and changes nothing, and the builder refuses it.

  Running it again adds nothing: an account already there is reused, a membership already there
  kept.
  """

  require Ash.Query

  alias MishkaAutomation.{Project, ProjectMember, Provision}
  alias MishkaCmsCore.Dev.Seeds
  alias MishkaCmsCore.Install.Bootstrap

  @roles [
    {"automation_viewer",
     ["admin:dashboard:automation:workflow", "admin:dashboard:automation:project"]}
  ]

  @doc "Seeds the role accounts on `site_id`; answers the accounts' emails."
  @spec roles(String.t()) :: %{accounts: [String.t()]}
  def roles(site_id) do
    {:ok, _names} = Bootstrap.ensure_permissions(Provision.permissions())
    [viewer] = Seeds.seed_role_accounts(site_id, @roles)

    for project <- Ash.read!(Project, tenant: site_id, authorize?: false, page: false),
        not member?(project, viewer, site_id) do
      MishkaAutomation.add_member!(
        %{project_id: project.id, user_id: viewer.id, role: :viewer},
        tenant: site_id,
        authorize?: false
      )
    end

    %{accounts: [to_string(viewer.email)]}
  end

  defp member?(project, user, site_id) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project.id and user_id == ^user.id)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end
end
