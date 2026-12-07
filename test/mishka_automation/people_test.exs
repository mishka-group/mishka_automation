# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PeopleTest do
  @moduledoc """
  A master's name on a site's records (#56's Owner, #29's and #57's Started by): a master holding
  the user area reads the master's name, on All sites and looking at the site; a site's admin
  reads "a master" and never the name or the address; a site's own people keep their name. A name
  is read from the address (`MishkaAutomation.People.display/1`).
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{People, ProjectMember, Run, Workflow}
  alias MishkaCmsCore.Accounts.AdminSite

  @draft %{
    "triggers" => [%{"type" => "manual"}],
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
    project = create_project!(%{name: "Ops"}, opts)

    workflow =
      %{project_id: project.id, draft: @draft}
      |> published_workflow!(opts)

    run = start_run!(%{workflow_id: workflow.id}, opts)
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

    refute read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site) =~
             People.display(email)
  end

  test "the level history names the master who published it, as the reader may see them", ctx do
    texts = fn actor ->
      ctx.workflow.id
      |> MishkaAutomation.level_history!(actor: actor, tenant: ctx.site.id, load: [:by_text])
      |> Enum.map(& &1.by_text)
    end

    assert texts.(ctx.admin) == ["a master"]
    assert texts.(ctx.master) == [People.display(ctx.master.email)]
  end

  test "the version the master published names them as the reader may see them", ctx do
    texts = fn actor ->
      MishkaAutomation.Version
      |> Ash.Query.for_read(:for_workflow, %{workflow_id: ctx.workflow.id},
        actor: actor,
        tenant: ctx.site.id
      )
      |> Ash.Query.load(:published_by_text)
      |> Ash.read!()
      |> Enum.map(& &1.published_by_text)
    end

    assert texts.(ctx.admin) == ["a master"]
    assert texts.(AdminSite.acting(ctx.master, ctx.site.id)) == [People.display(ctx.master.email)]
  end

  test "the master who paused and archived a workflow is named as the reader may see them", ctx do
    {:ok, paused} =
      MishkaAutomation.Scope.update(ctx.workflow, :pause, %{reason: "A break"}, ctx.master)

    {:ok, _archived} =
      MishkaAutomation.Scope.update(paused, :archive, %{reason: "Done"}, ctx.master)

    assert read(Workflow, ctx.workflow.id, :archived_by_text, ctx.admin, ctx.site) == "a master"
    assert read(Workflow, ctx.workflow.id, :paused_by_text, ctx.admin, ctx.site) == "a master"

    assert read(Workflow, ctx.workflow.id, :archived_by_text, ctx.master, ctx.site) ==
             People.display(ctx.master.email)
  end

  test "people read by id name a master as the reader may see them", ctx do
    names = fn actor ->
      [ctx.master.id, ctx.admin.id, nil, ctx.master.id]
      |> People.by_id(actor)
      |> Map.new(fn {id, %{name: name}} -> {id, name} end)
    end

    assert names.(ctx.admin) == %{
             ctx.master.id => "a master",
             ctx.admin.id => People.display(ctx.admin.email)
           }

    assert names.(ctx.master)[ctx.master.id] == People.display(ctx.master.email)
    assert People.by_id([nil], ctx.admin) == %{}
  end

  test "another master looking at the site reads the master's name", ctx do
    other = ctx.site.id |> then(&AdminSite.acting(create_user_with_permissions!(["*"]), &1))
    name = People.display(ctx.master.email)

    assert read(Workflow, ctx.workflow.id, :owner_text, other, ctx.site) == name
    assert read(Run, ctx.run.id, :started_by_text, other, ctx.site) == "#{name}, by hand"
    assert member_text(ctx, other) == [name]
  end

  test "the master reads their own name and \"you\"", ctx do
    me = AdminSite.acting(ctx.master, ctx.site.id)

    assert read(Workflow, ctx.workflow.id, :owner_text, me, ctx.site) ==
             People.display(ctx.master.email)

    assert read(Run, ctx.run.id, :started_by_text, me, ctx.site) == "you, by hand"
  end

  test "a site's own owner keeps their name", ctx do
    workflow =
      create_workflow!(%{project_id: ctx.project.id, draft: @draft},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    viewer = create_user_with_permissions!(["*"], site_id: ctx.site.id)

    assert read(Workflow, workflow.id, :owner_text, viewer, ctx.site) ==
             People.display(ctx.admin.email)
  end

  test "the rows of the Runs page in one site name the master", ctx do
    for _ <- 1..3,
        do:
          start_run!(%{workflow_id: ctx.workflow.id},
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

  test "a person's name and initials are read from their address" do
    assert People.display("lena.fischer@site.test") == "Lena Fischer"
    assert People.display("omid_rahimi@site.test") == "Omid Rahimi"
    assert People.initials("Lena Fischer") == "LF"
    assert People.initials("Tara") == "T"
  end
end
