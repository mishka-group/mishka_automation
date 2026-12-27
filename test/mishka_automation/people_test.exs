# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PeopleTest do
  @moduledoc """
  A master's name on a site's records (#56's Owner, #29's and #57's Started by): a master holding
  the user area reads the master's name, on All sites and looking at the site; a site's admin
  reads "A master" and never the name or the address; a site's own people keep their name. A name
  is the one the account carries when it has one, else the one read from the address
  (`MishkaAutomation.People.display/1`), and reading it adds no query.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{People, ProjectMember, Run, SavedTemplate, Scope, Template, Workflow}
  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Template.Questions
  alias MishkaAutomationWeb.Control.Page, as: Control
  alias MishkaAutomationWeb.People.Page
  alias MishkaCmsCore.Accounts.{AdminSite, User}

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

  test "the address a bot is made with is shown nowhere: it goes by its name, else \"A bot\"" do
    address = Ash.UUID.generate() |> MishkaAutomation.Bots.Account.address() |> Ash.CiString.new()

    assert People.display(%{email: address, name: "Desk bot"}) == "Desk bot"
    assert People.display(%{email: address, name: nil}) == "A bot"
    assert People.display(to_string(address)) == "A bot"
    assert People.address(%{email: address}) == nil
    assert People.address(%{email: "jonas@site.test"}) == "jonas@site.test"
  end

  test "a site's admin reads \"a master\" for the master's workflow, run and membership", ctx do
    email = to_string(ctx.master.email)

    assert unmarked(read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site)) ==
             "A master"

    assert unmarked(read(Run, ctx.run.id, :started_by_text, ctx.admin, ctx.site)) ==
             "A master, by hand"

    assert member_text(ctx, ctx.admin) == ["A master"]
    refute unmarked(read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site)) =~ email

    refute unmarked(read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site)) =~
             People.display(email)
  end

  test "the level history names the master who published it, as the reader may see them", ctx do
    texts = fn actor ->
      ctx.workflow.id
      |> MishkaAutomation.level_history!(actor: actor, tenant: ctx.site.id, load: [:by_text])
      |> Enum.map(& &1.by_text)
    end

    assert texts.(ctx.admin) == ["A master"]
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

    assert texts.(ctx.admin) == ["A master"]
    assert texts.(AdminSite.acting(ctx.master, ctx.site.id)) == [People.display(ctx.master.email)]
  end

  test "the master who paused and archived a workflow is named as the reader may see them", ctx do
    {:ok, paused} =
      MishkaAutomation.Scope.update(ctx.workflow, :pause, %{reason: "A break"}, ctx.master)

    {:ok, _archived} =
      MishkaAutomation.Scope.update(paused, :archive, %{reason: "Done"}, ctx.master)

    assert read(Workflow, ctx.workflow.id, :archived_by_text, ctx.admin, ctx.site) == "A master"
    assert read(Workflow, ctx.workflow.id, :paused_by_text, ctx.admin, ctx.site) == "A master"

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
             ctx.master.id => "A master",
             ctx.admin.id => People.display(ctx.admin.email)
           }

    assert names.(ctx.master)[ctx.master.id] == People.display(ctx.master.email)
    assert People.by_id([nil], ctx.admin) == %{}
  end

  test "another master looking at the site reads the master's name", ctx do
    other = ctx.site.id |> then(&AdminSite.acting(create_user_with_permissions!(["*"]), &1))
    name = People.display(ctx.master.email)

    assert read(Workflow, ctx.workflow.id, :owner_text, other, ctx.site) == name

    assert unmarked(read(Run, ctx.run.id, :started_by_text, other, ctx.site)) ==
             "#{name}, by hand"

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

    assert Enum.all?(rows, &(unmarked(&1.started_by_text) == "A master, by hand"))
  end

  test "a person's name and initials are read from their address" do
    assert People.display("lena.fischer@site.test") == "Lena Fischer"
    assert People.display("owen_ward@site.test") == "Owen Ward"
    assert People.initials("Lena Fischer") == "LF"
    assert People.initials("Tara") == "T"
  end

  defp name!(user, name) do
    {:ok, stored} = Ash.get(User, user.id, action: :master_get, authorize?: false)

    stored
    |> Ash.Changeset.for_update(:master_form_update, %{name: name}, authorize?: false)
    |> Ash.update!()
  end

  describe "a site's admin who may not read the core's accounts" do
    setup ctx do
      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      elsewhere = create_site!()

      %{
        other: other,
        stranger: create_user_with_permissions!(["probe:role"], site_id: elsewhere.id)
      }
    end

    test "reads who of the site a record points at, whatever its relationship found", ctx do
      records = [
        %{user_id: ctx.other.id, user: nil},
        %{user_id: ctx.other.id, user: %{email: %Ash.ForbiddenField{field: :email}, name: nil}},
        %{user_id: ctx.admin.id, user: nil},
        %{user_id: ctx.stranger.id, user: nil},
        %{user_id: ctx.master.id, user: nil},
        %{user_id: Ash.UUID.generate(), user: nil},
        %{user_id: nil, user: nil}
      ]

      {names, asked} = queries(fn -> People.names(records, :user, ctx.admin) end)

      assert names == [
               People.display(ctx.other.email),
               People.display(ctx.other.email),
               People.display(ctx.admin.email),
               "someone",
               "A master",
               "someone",
               nil
             ]

      assert length(asked) == 1
    end

    test "reads no address but the site's people's", ctx do
      shown = &People.shown_address(&1, ctx.admin)
      assert shown.(ctx.other) == to_string(ctx.other.email)
      assert shown.(ctx.stranger) == nil
      assert shown.(ctx.master) == nil
      assert People.shown_address(ctx.master, ctx.master) == to_string(ctx.master.email)
      assert People.shown(ctx.stranger, ctx.master) == People.display(ctx.stranger.email)

      looking = AdminSite.acting(ctx.master, ctx.site.id)
      assert People.shown(ctx.stranger, looking) == People.display(ctx.stranger.email)
    end

    test "reads who made an alert, saved a template and published a version", ctx do
      opts = [actor: ctx.other, tenant: ctx.site.id]
      name = People.display(ctx.other.email)

      MishkaAutomation.create_alert!(
        %{name: "Errors", source: "step", level: "error", more_than: 2, within: 5}
        |> Map.merge(%{people: [ctx.other.id], quiet: false}),
        opts
      )

      assert [%{alert: %{made_by_text: ^name}}] = Control.alerts(ctx.admin)

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts)
      template = %{workflow_id: workflow.id, name: "Ours", description: "Ours", who: :site}

      {:ok, _saved} =
        Scope.create(SavedTemplate, :save_from_workflow, template, ctx.other, ctx.site.id)

      assert [%{source: ^name}] =
               %{actor: ctx.admin, site_id: ctx.site.id}
               |> Template.list()
               |> Enum.filter(& &1.saved?)

      assert [%{published_by_text: ^name}] =
               MishkaAutomation.Version
               |> Ash.Query.for_read(:for_workflow, %{workflow_id: workflow.id},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.Query.load(:published_by_text)
               |> Ash.read!()
    end

    test "is offered the site's people as who answers a template's cards", ctx do
      ProjectMember
      |> Ash.Changeset.for_create(
        :add,
        %{project_id: ctx.project.id, user_id: ctx.other.id, role: :editor},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

      options = Questions.approver_key(%{actor: ctx.admin, site_id: ctx.site.id})[:options]
      assert {to_string(ctx.other.email), "user:" <> ctx.other.id} in options
      refute Enum.any?(options, fn {_label, value} -> value == "user:" <> ctx.master.id end)
    end
  end

  describe "the name an account carries" do
    test "is shown when set, and the one read from the address otherwise" do
      assert People.display(%{email: "lena.fischer@site.test", name: "Lena F."}) == "Lena F."
      assert People.display(%{email: "lena.fischer@site.test", name: nil}) == "Lena Fischer"
      assert People.display(%{email: "lena.fischer@site.test", name: ""}) == "Lena Fischer"

      assert People.display(%{email: Ash.CiString.new("lena.fischer@site.test")}) ==
               "Lena Fischer"

      assert People.display("lena.fischer@site.test", "Lena F.") == "Lena F."
      assert People.display("lena.fischer@site.test", nil) == "Lena Fischer"
    end

    test "names a site's owner on a workflow, with the same queries as the address does", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      workflow =
        create_workflow!(%{project_id: ctx.project.id, draft: @draft},
          actor: owner,
          tenant: ctx.site.id
        )

      {before_name, before} =
        queries(fn -> read(Workflow, workflow.id, :owner_text, ctx.admin, ctx.site) end)

      assert before_name == People.display(owner.email)

      name!(owner, "Zed Quill")

      {named, after_name} =
        queries(fn -> read(Workflow, workflow.id, :owner_text, ctx.admin, ctx.site) end)

      assert named == "Zed Quill"
      assert length(after_name) == length(before)
    end

    test "names people read by id, a master by the reader's right to see them", ctx do
      owner = create_user_with_permissions!(["probe:role"], site_id: ctx.site.id)
      name!(owner, "Zed Quill")
      name!(ctx.master, "Maria Lund")

      for actor <- [ctx.admin, ctx.master] do
        assert People.by_id([owner.id], actor)[owner.id].name == "Zed Quill"
      end

      assert People.by_id([ctx.master.id], ctx.admin)[ctx.master.id].name == "A master"
      assert People.by_id([ctx.master.id], ctx.master)[ctx.master.id].name == "Maria Lund"
    end

    test "keeps a master's name from a site's admin, whichever way it is read", ctx do
      master = name!(ctx.master, "Maria Lund")

      assert unmarked(read(Workflow, ctx.workflow.id, :owner_text, ctx.admin, ctx.site)) ==
               "A master"

      assert unmarked(read(Run, ctx.run.id, :started_by_text, ctx.admin, ctx.site)) ==
               "A master, by hand"

      other = AdminSite.acting(create_user_with_permissions!(["*"]), ctx.site.id)

      assert unmarked(read(Workflow, ctx.workflow.id, :owner_text, other, ctx.site)) ==
               "Maria Lund"

      assert unmarked(read(Run, ctx.run.id, :started_by_text, other, ctx.site)) ==
               "Maria Lund, by hand"

      me = AdminSite.acting(master, ctx.site.id)
      assert unmarked(read(Workflow, ctx.workflow.id, :owner_text, me, ctx.site)) == "Maria Lund"
    end

    test "is the name on the People page, which finds a person by it too", ctx do
      person =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      name!(person, "Zed Quill")
      reader = ctx.admin

      %{people: [found]} = Roster.page(ctx.site.id, %{q: "quill"}, 0, 10)
      assert found.id == person.id
      assert found.name == "Zed Quill"
      assert Page.name(found, reader) == "Zed Quill"

      assert Page.name(Roster.one(ctx.site.id, ctx.admin.id), reader) ==
               People.display(ctx.admin.email)
    end
  end
end
