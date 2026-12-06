# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.Seeds do
  @moduledoc """
  Automation's part of a development site's seed (`MishkaAutomation.Hooks.Seed`): the role
  accounts a permission check is seen working with.

    * `automation_viewer@<site>.test` holds Automation's read areas
      (`admin:dashboard:automation:workflow`, `…:project`) and is a `viewer` of every project of
      the site: it sees the workflows and their runs and changes nothing, and the builder refuses it.

  Running it again adds nothing: an account already there is reused, a membership already there
  kept.
  """

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Project, ProjectMember, Provision}
  alias MishkaCmsCore.Dev.Seeds
  alias MishkaCmsCore.Install.Bootstrap

  @roles [
    {"automation_viewer",
     ["admin:dashboard:automation:workflow", "admin:dashboard:automation:project"]}
  ]

  @doc """
  Seeds the role accounts on `site_id`; answers the accounts' emails. The viewer's memberships of
  the site are read once, and it is added to each project it is not in yet through
  `MishkaAutomation.ProjectMember`'s `:add` (`MishkaAutomation.Dev.Generator.project_member/1`).
  """
  @spec roles(String.t()) :: %{accounts: [String.t()]}
  def roles(site_id) do
    {:ok, _names} = Bootstrap.ensure_permissions(Provision.permissions())
    [viewer] = Seeds.seed_role_accounts(site_id, @roles)
    joined = joined(viewer, site_id)

    for project <- Ash.read!(Project, tenant: site_id, authorize?: false, page: false),
        not MapSet.member?(joined, project.id) do
      [project_id: project.id, user_id: viewer.id, role: :viewer, tenant: site_id]
      |> Generator.project_member()
      |> Generator.generate()
    end

    %{accounts: [to_string(viewer.email)]}
  end

  defp joined(user, site_id) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^user.id)
    |> Ash.Query.select([:project_id])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> MapSet.new(& &1.project_id)
  end
end
