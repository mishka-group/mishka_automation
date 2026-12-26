# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.FirstProjectTest do
  use MishkaAutomation.Test.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  require Ash.Query

  alias MishkaAutomation.{Project, ProjectMember, Workflow}

  @workflow "admin:dashboard:automation:workflow"
  @project "admin:dashboard:automation:project"

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, admin: admin}
  end

  defp projects(site), do: Ash.read!(Project, tenant: site.id, authorize?: false)

  defp role(site, project, user) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project.id and user_id == ^user.id)
    |> Ash.read_one!(tenant: site.id, authorize?: false)
    |> Map.get(:role)
  end

  describe "a new workflow names a new project" do
    test "the project is made with it, and its maker is the project's first publisher", ctx do
      workflow =
        MishkaAutomation.create_workflow!(%{name: "Digest", new_project: "Shop"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert [%{name: "Shop"} = shop] = projects(ctx.site)
      assert workflow.project_id == shop.id
      assert role(ctx.site, shop, ctx.admin) == :publisher
    end

    test "a person who may not manage projects makes neither the project nor the workflow",
         ctx do
      editor = create_user_with_permissions!([@workflow], site_id: ctx.site.id)

      assert {:error, _error} =
               MishkaAutomation.create_workflow(%{name: "Digest", new_project: "Shop"},
                 actor: editor,
                 tenant: ctx.site.id
               )

      assert projects(ctx.site) == []
      assert Ash.read!(Workflow, tenant: ctx.site.id, authorize?: false) == []
    end

    test "a project picked by id wins over a name, and no project is made", ctx do
      content =
        MishkaAutomation.create_project!(%{name: "Content"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      workflow =
        MishkaAutomation.create_workflow!(
          %{name: "Digest", project_id: content.id, new_project: "Shop"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert workflow.project_id == content.id
      assert [%{name: "Content"}] = projects(ctx.site)
    end

    test "with the project area alone, a person makes a project and a workflow in it", ctx do
      maker = create_user_with_permissions!([@workflow, @project], site_id: ctx.site.id)

      workflow =
        MishkaAutomation.create_workflow!(%{name: "Digest", new_project: "Ops"},
          actor: maker,
          tenant: ctx.site.id
        )

      assert [%{name: "Ops"} = ops] = projects(ctx.site)
      assert workflow.project_id == ops.id
      assert role(ctx.site, ops, maker) == :publisher
    end

    test "a name the site already has is refused of the name typed, and nothing is made", ctx do
      MishkaAutomation.create_project!(%{name: "Shop"}, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, %{errors: [%{field: :new_project} = error]}} =
               MishkaAutomation.create_workflow(%{name: "Digest", new_project: "shop"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert unmarked(Exception.message(error)) =~ ~s(has a project "shop" already)
      assert [%{name: "Shop"}] = projects(ctx.site)
      assert Ash.read!(Workflow, tenant: ctx.site.id, authorize?: false) == []
    end
  end

  describe "the first workflow of a site" do
    test "with no project picked or named, it makes the site's General project", ctx do
      workflow =
        MishkaAutomation.create_workflow!(%{name: "Digest"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert [%{name: "General"} = general] = projects(ctx.site)
      assert workflow.project_id == general.id
      assert role(ctx.site, general, ctx.admin) == :publisher
    end

    test "once the site has a project, a workflow without one is refused and none is made",
         ctx do
      MishkaAutomation.create_project!(%{name: "Content"}, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, %Ash.Error.Invalid{}} =
               MishkaAutomation.create_workflow(%{name: "Digest"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )

      assert [%{name: "Content"}] = projects(ctx.site)
    end
  end
end
