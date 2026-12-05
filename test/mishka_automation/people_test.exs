# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PeopleTest do
  @moduledoc """
  A master's name on a site's records (#56's Owner, #29's and #57's Started by): a master holding
  the user area reads the master's address, on All sites and looking at the site; a site's admin
  reads "a master" and never the address; a site's own people keep their address.
  """
  use MishkaAutomation.DataCase, async: false

  require Ash.Query

  alias MishkaAutomation.{ProjectMember, Run, Workflow}
  alias MishkaCmsCore.Accounts.AdminSite

  @draft %{
    "trigger" => %{"type" => "manual"},
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "meta" => %{"name" => "Digest"}
  }

  setup do
    site = create_site!()
    master = create_user_with_permissions!(["*"])
    opts = [actor: master, tenant: site.id]
    project = MishkaAutomation.create_project!(%{name: "Ops"}, opts)

    workflow =
      %{project_id: project.id, draft: @draft}
      |> MishkaAutomation.create_workflow!(opts)
      |> MishkaAutomation.publish_workflow!(opts)

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    %{site: site, master: master, project: project, workflow: workflow, run: run, admin: admin}
  end

  defp read(resource, id, field, actor, site) do
    resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(field)
    |> Ash.read_one!(actor: actor, tenant: site.id)
    |> Map.fetch!(field)
  end

  defp member_text(ctx, actor) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^ctx.project.id)
    |> Ash.Query.load(:user_text)
    |> Ash.read!(actor: actor, tenant: ctx.site.id)
    |> Enum.map(& &1.user_text)
  end

  test "a site's admin reads \"a master\" for the master's workflow, run and membership", ctx do
    email = to_string(ctx.master.email)

    assert read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site) == "a master"
    assert read(Run, ctx.run.id, :started_by_text, ctx.admin, ctx.site) == "a master, by hand"
    assert member_text(ctx, ctx.admin) == ["a master"]
    refute read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site) =~ email
  end

  test "the level history names the master who published it, as the reader may see them", ctx do
    texts = fn actor ->
      ctx.workflow.id
      |> MishkaAutomation.level_history!(actor: actor, tenant: ctx.site.id, load: [:by_text])
      |> Enum.map(& &1.by_text)
    end

    assert texts.(ctx.admin) == ["a master"]
    assert texts.(ctx.master) == [to_string(ctx.master.email)]
  end

  test "another master looking at the site reads the master's address", ctx do
    other = ctx.site.id |> then(&AdminSite.acting(create_user_with_permissions!(["*"]), &1))
    email = to_string(ctx.master.email)

    assert read(Workflow, ctx.workflow.id, :owner_text, other, ctx.site) == email
    assert read(Run, ctx.run.id, :started_by_text, other, ctx.site) == "#{email}, by hand"
    assert member_text(ctx, other) == [email]
  end

  test "the master reads their own address and \"you\"", ctx do
    me = AdminSite.acting(ctx.master, ctx.site.id)

    assert read(Workflow, ctx.workflow.id, :owner_text, me, ctx.site) ==
             to_string(ctx.master.email)

    assert read(Run, ctx.run.id, :started_by_text, me, ctx.site) == "you, by hand"
  end

  test "a site's own owner keeps their address", ctx do
    workflow =
      MishkaAutomation.create_workflow!(%{project_id: ctx.project.id, draft: @draft},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    viewer = create_user_with_permissions!(["*"], site_id: ctx.site.id)

    assert read(Workflow, workflow.id, :owner_text, viewer, ctx.site) ==
             to_string(ctx.admin.email)
  end

  test "the rows of the Runs page in one site name the master", ctx do
    for _ <- 1..3,
        do:
          MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id},
            actor: ctx.master,
            tenant: ctx.site.id
          )

    rows =
      Run
      |> Ash.Query.for_read(:list, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.Query.load(MishkaAutomation.Run.List.loads(ctx.admin))
      |> Ash.read!()

    assert Enum.all?(rows, &(&1.started_by_text == "a master, by hand"))
  end
end
