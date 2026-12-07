# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SeedsTest do
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Dev.Seeds

  setup do
    site = create_site!()
    owner = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: owner, tenant: site.id)
    %{site: site, project: project}
  end

  test "a site gets an Automation reader who sees its projects' workflows and changes none",
       ctx do
    %{accounts: [email]} = Seeds.roles(ctx.site.id)
    assert email == "automation_viewer@#{ctx.site.name}.test"

    reader =
      MishkaCmsCore.Accounts.User
      |> Ash.Query.filter(email == ^email)
      |> Ash.read_one!(authorize?: false, load: [:permissions])

    assert reader.site_id == ctx.site.id

    assert Enum.sort(Enum.map(reader.permissions, & &1.name)) == [
             "admin:dashboard:automation:project",
             "admin:dashboard:automation:workflow"
           ]

    assert [%{role: :viewer}] =
             MishkaAutomation.ProjectMember
             |> Ash.Query.filter(user_id == ^reader.id and project_id == ^ctx.project.id)
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    workflow =
      create_workflow!(%{name: "Read me", project_id: ctx.project.id},
        authorize?: false,
        tenant: ctx.site.id
      )

    assert {:ok, _seen} =
             Ash.get(MishkaAutomation.Workflow, workflow.id, actor: reader, tenant: ctx.site.id)

    refute Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, reader,
             tenant: ctx.site.id
           )
  end

  test "seeding again adds no second account or membership", ctx do
    Seeds.roles(ctx.site.id)
    Seeds.roles(ctx.site.id)

    assert [_one] =
             MishkaAutomation.ProjectMember
             |> Ash.Query.filter(project_id == ^ctx.project.id and role == :viewer)
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "the installer's seed runs the roles part under Automation's key only", ctx do
    payload = %{key: "mishka_automation", part: "roles", site_id: ctx.site.id, reports: []}

    assert {:reply, %{reports: [%{accounts: [_email]}]}} =
             MishkaAutomation.Hooks.Seed.call(payload)

    other = %{payload | key: "mishka_blog"}
    assert {:reply, ^other} = MishkaAutomation.Hooks.Seed.call(other)
  end

  test "the samples part needs a master among the seed's users", ctx do
    site_user = %{id: Ecto.UUID.generate(), site_id: ctx.site.id}

    payload = %{
      key: "mishka_automation",
      part: "samples",
      site_id: ctx.site.id,
      users: [site_user],
      reports: []
    }

    assert {:reply, %{reports: [%{error: :no_master}]}} =
             MishkaAutomation.Hooks.Seed.call(payload)
  end
end
