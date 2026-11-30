# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProjectTest do
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Resources.Checks.ProjectRole

  @workflow "admin:dashboard:automation:workflow"
  @project "admin:dashboard:automation:project"

  @draft %{
    "meta" => %{"name" => "Digest"},
    "trigger" => %{"type" => "manual"},
    "steps" => [
      %{
        "id" => "fetch",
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

  defp opts(ctx, actor), do: [actor: actor, tenant: ctx.site.id]

  defp workflow!(ctx, project) do
    MishkaAutomation.create_workflow!(
      %{project_id: project.id, draft: @draft},
      opts(ctx, ctx.manager)
    )
  end

  test "the person who makes a project is its publisher, and its slug comes from its name", ctx do
    project = Ash.load!(ctx.content, [:members, :member_count], opts(ctx, ctx.manager))
    assert project.slug == "content"
    assert Enum.any?(project.members, &(&1.user_id == ctx.manager.id and &1.role == :publisher))

    again = MishkaAutomation.create_project!(%{name: "Content"}, opts(ctx, ctx.manager))
    assert again.slug != "content"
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
end
