# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowDraftTest do
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.WorkflowDraft

  @workflow "admin:dashboard:automation:workflow"

  @draft %{
    "trigger" => %{"type" => "manual"},
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      }
    ]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Wait", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    %{site: site, admin: admin, project: project, workflow: workflow}
  end

  defp save(ctx, name, actor \\ nil) do
    MishkaAutomation.save_draft_as(
      %{workflow_id: ctx.workflow.id, name: name, draft: @draft},
      actor: actor || ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp member(ctx, role) do
    user = create_user_with_permissions!([@workflow], site_id: ctx.site.id)

    MishkaAutomation.add_member!(%{project_id: ctx.project.id, user_id: user.id, role: role},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    user
  end

  test "a named draft keeps the draft and who wrote it", ctx do
    assert {:ok, saved} = save(ctx, "Before the loop")
    assert saved.draft == @draft
    assert saved.made_by_id == ctx.admin.id

    assert [%{name: "Before the loop"}] =
             MishkaAutomation.named_drafts!(ctx.workflow.id,
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "a name is used once per workflow; replacing writes over it", ctx do
    {:ok, saved} = save(ctx, "Before the loop")
    assert {:error, error} = save(ctx, "Before the loop")
    assert Exception.message(error) =~ "already has that name"

    newer = put_in(@draft, ["groups", Access.at(0), "name"], "Newer")

    assert {:ok, %{draft: ^newer}} =
             MishkaAutomation.replace_named_draft(saved, newer,
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "a copy takes the next free name and the same draft", ctx do
    {:ok, saved} = save(ctx, "Before the loop")
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    assert {:ok, %{name: "Before the loop copy", draft: @draft}} =
             MishkaAutomation.fork_draft(saved.id, ctx.workflow.id, opts)

    assert {:ok, %{name: "Before the loop copy 2"}} =
             MishkaAutomation.fork_draft(saved.id, ctx.workflow.id, opts)
  end

  test "a copy is made only from the named workflow's drafts, and only where the actor edits",
       ctx do
    other_project =
      MishkaAutomation.create_project!(%{name: "Other"}, actor: ctx.admin, tenant: ctx.site.id)

    other =
      MishkaAutomation.create_workflow!(
        %{name: "Other", project_id: other_project.id, draft: @draft},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    {:ok, theirs} =
      MishkaAutomation.save_draft_as(%{workflow_id: other.id, name: "Theirs", draft: @draft},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    editor = member(ctx, :editor)

    MishkaAutomation.add_member!(
      %{project_id: other_project.id, user_id: editor.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    opts = [actor: editor, tenant: ctx.site.id]

    assert {:error, error} = MishkaAutomation.fork_draft(theirs.id, ctx.workflow.id, opts)
    assert Exception.message(error) =~ "That draft is gone."

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.fork_draft(theirs.id, other.id, opts)

    assert ["Theirs"] =
             other.id
             |> MishkaAutomation.named_drafts!(actor: ctx.admin, tenant: ctx.site.id)
             |> Enum.map(& &1.name)

    assert [] =
             MishkaAutomation.named_drafts!(ctx.workflow.id,
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "a draft is deleted", ctx do
    {:ok, saved} = save(ctx, "Gone soon")
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    assert :ok = MishkaAutomation.discard_draft(saved, opts)
    assert [] = MishkaAutomation.named_drafts!(ctx.workflow.id, opts)
  end

  test "a master on All sites reads one draft by id and deletes it with no site", ctx do
    {:ok, saved} = save(ctx, "Any site")
    master = create_user_with_permissions!(["admin:dashboard:automation:*"])

    assert {:ok, %{id: id} = found} =
             Ash.get(WorkflowDraft, saved.id, action: :read_any, actor: master)

    assert id == saved.id

    assert :ok =
             found
             |> Ash.Changeset.for_destroy(:master_destroy, %{}, actor: master)
             |> Ash.destroy()

    assert [] =
             MishkaAutomation.named_drafts!(ctx.workflow.id,
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "the 21st named draft deletes the oldest; 20 are kept", ctx do
    for n <- 1..21, do: {:ok, _} = save(ctx, "Draft #{n}")

    names =
      ctx.workflow.id
      |> MishkaAutomation.named_drafts!(actor: ctx.admin, tenant: ctx.site.id)
      |> Enum.map(& &1.name)

    assert length(names) == 20
    refute "Draft 1" in names
    assert "Draft 21" in names
  end

  test "another site reads nothing and cannot save on this workflow", ctx do
    {:ok, _saved} = save(ctx, "Mine")
    other = create_site!()

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:ok, []} =
             MishkaAutomation.named_drafts(ctx.workflow.id, actor: stranger, tenant: other.id)

    assert {:error, _refused} =
             MishkaAutomation.save_draft_as(
               %{workflow_id: ctx.workflow.id, name: "Theirs", draft: @draft},
               actor: stranger,
               tenant: other.id
             )
  end

  test "a user without the workflow area reads and writes nothing; a viewer only reads", ctx do
    {:ok, _saved} = save(ctx, "Mine")
    outsider = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: ctx.site.id)

    refute match?(
             {:ok, [_ | _]},
             MishkaAutomation.named_drafts(ctx.workflow.id, actor: outsider, tenant: ctx.site.id)
           )

    assert {:error, %Ash.Error.Forbidden{}} = save(ctx, "Outsider's", outsider)

    viewer = member(ctx, :viewer)

    assert {:ok, [_one]} =
             MishkaAutomation.named_drafts(ctx.workflow.id, actor: viewer, tenant: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} = save(ctx, "Viewer's", viewer)
    assert {:ok, _saved} = save(ctx, "Editor's", member(ctx, :editor))
  end

  test "a saved draft is broadcast on its workflow's topic", ctx do
    MishkaCmsCore.PubSub
    |> Phoenix.PubSub.subscribe("automation:workflow_draft:#{ctx.workflow.id}")

    {:ok, saved} = save(ctx, "Heard")

    assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %WorkflowDraft{id: id}}}
    assert id == saved.id
  end
end
