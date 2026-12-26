# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProjectTest do
  use MishkaAutomation.Test.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole

  @workflow "admin:dashboard:automation:workflow"
  @project "admin:dashboard:automation:project"

  @draft %{
    "meta" => %{"name" => "Digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ]
  }

  setup do
    site = create_site!()
    other = create_site!()
    manager = create_user_with_permissions!([@workflow, @project], site_id: site.id)

    content =
      MishkaAutomation.create_project!(%{name: "Content"}, actor: manager, tenant: site.id)

    support =
      MishkaAutomation.create_project!(%{name: "Support"}, actor: manager, tenant: site.id)

    people =
      for role <- ProjectRole.roles(), into: %{} do
        user = create_user_with_permissions!([@workflow], site_id: site.id)
        member!(site, manager, content, user, role)
        {role, user}
      end

    %{
      site: site,
      other: other,
      manager: manager,
      content: content,
      support: support,
      people: people,
      outsider: create_user_with_permissions!([@workflow], site_id: site.id)
    }
  end

  defp member!(site, actor, project, user, role) do
    MishkaAutomation.add_member!(%{project_id: project.id, user_id: user.id, role: role},
      actor: actor,
      tenant: site.id
    )
  end

  defp workflow!(ctx, project) do
    MishkaAutomation.create_workflow!(
      %{project_id: project.id, draft: Map.put(@draft, "limits", %{"level" => 2})},
      opts(ctx, ctx.manager)
    )
  end

  test "the person who makes a project is its publisher, and its slug comes from its name", ctx do
    project = Ash.load!(ctx.content, [:members, :member_count], opts(ctx, ctx.manager))
    assert project.slug == "content"
    assert Enum.any?(project.members, &(&1.user_id == ctx.manager.id and &1.role == :publisher))

    again = MishkaAutomation.create_project!(%{name: "Content!"}, opts(ctx, ctx.manager))
    assert again.slug == "content-2"
  end

  test "a name the site has is refused, made or renamed, letters big or small; another site may have it",
       ctx do
    taken = fn {:error, %{errors: [%{field: :name} = error]}} ->
      unmarked(Exception.message(error)) =~ ~s(This site has a project "content" already.)
    end

    assert taken.(MishkaAutomation.create_project(%{name: " content "}, opts(ctx, ctx.manager)))

    assert taken.(
             MishkaAutomation.update_project(
               ctx.support,
               %{name: "content"},
               opts(ctx, ctx.manager)
             )
           )

    assert {:ok, %{name: "CONTENT"}} =
             MishkaAutomation.update_project(
               ctx.content,
               %{name: "CONTENT", description: "Its own name, in capitals"},
               opts(ctx, ctx.manager)
             )

    neighbour = create_user_with_permissions!([@project], site_id: ctx.other.id)

    assert {:ok, _made} =
             MishkaAutomation.create_project(%{name: "Content"},
               actor: neighbour,
               tenant: ctx.other.id
             )
  end

  test "each role includes the ones before it" do
    assert ProjectRole.at_least(:viewer) == [:viewer, :runner, :editor, :publisher]
    assert ProjectRole.at_least(:editor) == [:editor, :publisher]
  end

  test "a viewer reads a workflow but cannot save its draft", ctx do
    workflow = workflow!(ctx, ctx.content)
    viewer = ctx.people.viewer

    assert {:ok, [%{id: id}]} = MishkaAutomation.list_workflows(opts(ctx, viewer))
    assert id == workflow.id

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.save_draft(workflow, @draft, opts(ctx, viewer))
  end

  test "an editor makes a workflow and saves its draft, but cannot publish it", ctx do
    editor = ctx.people.editor

    assert {:ok, workflow} =
             MishkaAutomation.create_workflow(
               %{project_id: ctx.content.id, draft: @draft},
               opts(ctx, editor)
             )

    assert {:ok, _} = MishkaAutomation.save_draft(workflow, @draft, opts(ctx, editor))

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.publish_workflow(workflow, opts(ctx, editor))
  end

  test "a publisher publishes, and its versions read by the same role", ctx do
    workflow = workflow!(ctx, ctx.content)
    publisher = ctx.people.publisher

    assert {:ok, _} = MishkaAutomation.publish_workflow(workflow, opts(ctx, publisher))
    assert [_] = MishkaAutomation.list_versions!(workflow.id, opts(ctx, ctx.people.viewer))
    assert [] = MishkaAutomation.list_versions!(workflow.id, opts(ctx, ctx.outsider))
  end

  test "a member of one project sees nothing of another, and cannot make one there", ctx do
    workflow!(ctx, ctx.support)
    editor = ctx.people.editor

    assert {:ok, []} = MishkaAutomation.list_workflows(opts(ctx, editor))
    assert {:ok, []} = MishkaAutomation.list_workflows(opts(ctx, ctx.outsider))

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.create_workflow(
               %{project_id: ctx.support.id, draft: @draft},
               opts(ctx, editor)
             )
  end

  test "a workflow cannot name a project of another site", ctx do
    elsewhere =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.other.id)

    theirs =
      MishkaAutomation.create_project!(%{name: "Theirs"}, actor: elsewhere, tenant: ctx.other.id)

    assert {:error, _} =
             MishkaAutomation.create_workflow(
               %{project_id: theirs.id, draft: @draft},
               opts(ctx, ctx.manager)
             )
  end

  test "only a publisher manages members, and nobody gives themselves a role", ctx do
    newcomer = create_user!(site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.add_member(
               %{project_id: ctx.content.id, user_id: newcomer.id, role: :viewer},
               opts(ctx, ctx.people.editor)
             )

    manager = ctx.manager

    assert {:error, _} =
             MishkaAutomation.add_member(
               %{project_id: ctx.support.id, user_id: manager.id, role: :viewer},
               opts(ctx, manager)
             )

    assert {:ok, _} =
             MishkaAutomation.add_member(
               %{project_id: ctx.content.id, user_id: newcomer.id, role: :viewer},
               opts(ctx, manager)
             )
  end

  test "a person of another site cannot be made a member", ctx do
    stranger = create_user!(site_id: ctx.other.id)

    assert {:error, _} =
             MishkaAutomation.add_member(
               %{project_id: ctx.content.id, user_id: stranger.id, role: :viewer},
               opts(ctx, ctx.manager)
             )
  end

  test "a project with workflows is not deleted; an empty one is", ctx do
    workflow!(ctx, ctx.content)
    assert {:error, _} = MishkaAutomation.destroy_project(ctx.content, opts(ctx, ctx.manager))
    assert :ok = MishkaAutomation.destroy_project(ctx.support, opts(ctx, ctx.manager))
  end

  test "moving needs the publisher role in both projects", ctx do
    workflow = workflow!(ctx, ctx.content)

    assert {:error, _} =
             MishkaAutomation.move_workflow(
               workflow,
               ctx.support.id,
               opts(ctx, ctx.people.publisher)
             )

    assert {:ok, moved} =
             MishkaAutomation.move_workflow(workflow, ctx.support.id, opts(ctx, ctx.manager))

    assert moved.project_id == ctx.support.id
  end

  test "a workflow never moves into a project of another site, a master's move included", ctx do
    workflow = workflow!(ctx, ctx.content)
    stranger = create_user_with_permissions!([@workflow, @project], site_id: ctx.other.id)

    there =
      MishkaAutomation.create_project!(%{name: "There"}, actor: stranger, tenant: ctx.other.id)

    master = create_user_with_permissions!(["admin:dashboard:*"])

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.move_workflow(workflow, there.id, opts(ctx, ctx.manager))

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.Scope.update(workflow, :move, %{project_id: there.id}, master)

    assert {:ok, %{project_id: project_id}} =
             MishkaAutomation.get_workflow(workflow.id, opts(ctx, ctx.manager))

    assert project_id == ctx.content.id
  end

  test "lowering a level never raises it, and keeps why", ctx do
    workflow = workflow!(ctx, ctx.content)
    publisher = ctx.people.publisher
    assert workflow.level == 2

    assert {:ok, lowered} =
             MishkaAutomation.lower_workflow_level(
               workflow,
               1,
               "A check failed",
               opts(ctx, publisher)
             )

    assert lowered.level == 1
    assert lowered.level_reason == "A check failed"
    assert lowered.draft["limits"]["level"] == 1

    assert {:ok, same} =
             MishkaAutomation.lower_workflow_level(lowered, 4, "No", opts(ctx, publisher))

    assert same.level == 1

    assert {:error, _} =
             MishkaAutomation.lower_workflow_level(lowered, 1, "", opts(ctx, publisher))
  end

  test "many workflows change at once, each by its own rules", ctx do
    first = workflow!(ctx, ctx.content)
    second = workflow!(ctx, ctx.content)
    publisher = ctx.people.publisher

    assert %Ash.BulkResult{status: :success, records: records} =
             MishkaAutomation.lower_workflow_level(
               [first, second],
               1,
               "Too many cards",
               opts(ctx, publisher) ++ [bulk_options: [return_records?: true]]
             )

    assert Enum.map(records, & &1.level) == [1, 1]

    assert %Ash.BulkResult{status: :error} =
             MishkaAutomation.lower_workflow_level([first], 1, "No", opts(ctx, ctx.people.viewer))
  end

  describe "Add people (Project.PeopleForm)" do
    defp add_people(ctx, user_ids, role) do
      MishkaAutomation.Project.PeopleForm
      |> Ash.Changeset.for_create(
        :add,
        %{project_id: ctx.support.id, user_ids: user_ids, role: role},
        actor: ctx.manager,
        tenant: ctx.site.id
      )
      |> Ash.create()
    end

    defp role_in(ctx, user) do
      MishkaAutomation.ProjectMember
      |> Ash.Query.filter(project_id == ^ctx.support.id and user_id == ^user.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end

    test "gives every person picked the role at once", ctx do
      %{viewer: one, runner: two} = ctx.people

      assert {:ok, %{added: 2}} = add_people(ctx, [one.id, two.id], :editor)
      assert role_in(ctx, one).role == :editor
      assert role_in(ctx, two).role == :editor
    end

    test "a person of another site is refused, and nobody is added", ctx do
      stranger = create_user_with_permissions!([@workflow], site_id: ctx.other.id)

      assert {:error, _refused} = add_people(ctx, [ctx.outsider.id, stranger.id], :runner)
      assert role_in(ctx, ctx.outsider) == nil
    end
  end
end
