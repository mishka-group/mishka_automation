# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PublishTest do
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.Builder.{PublishNote, RollBack}
  alias MishkaAutomation.Workflow
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Builder.FormWindow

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

    %{admin: admin, site: site, workflow: workflow}
  end

  # The draft's one open to-do item is a first try in the sandbox.
  defp tried(ctx) do
    MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id, sandbox: true},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    ctx
  end

  defp make(resource, action, params, actor) do
    resource
    |> Ash.Changeset.for_create(action, params, actor: actor)
    |> Ash.create(actor: actor)
  end

  test "the stage asks what changed: needed, at most 160 characters, and nothing is written",
       ctx do
    assert {:error, _} = make(PublishNote, :ask, %{note: ""}, ctx.admin)
    assert {:error, _} = make(PublishNote, :ask, %{note: String.duplicate("a", 161)}, ctx.admin)
    assert {:ok, %{note: "First"}} = make(PublishNote, :ask, %{note: " First "}, ctx.admin)

    workflow = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
    assert is_nil(workflow.live_version_id)
  end

  test "rolling back asks why and publishes the old version again as a new one", ctx do
    tried(ctx)
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    {:ok, workflow} = MishkaAutomation.go_live(ctx.workflow, %{note: "One"}, opts)
    {:ok, _workflow} = MishkaAutomation.go_live(workflow, %{note: "Two"}, opts)

    [_two, one] =
      MishkaAutomation.list_versions!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    assert {:error, _} =
             make(
               RollBack,
               :roll_back,
               %{workflow_id: ctx.workflow.id, version_id: one.id},
               ctx.admin
             )

    assert {:ok, %{number: 3, draft: draft}} =
             make(
               RollBack,
               :roll_back,
               %{workflow_id: ctx.workflow.id, version_id: one.id, reason: "Two broke it"},
               ctx.admin
             )

    assert [%{"id" => "wait"}] = draft["steps"]
  end

  test "the publish window says what a publish does and whether a run is in flight", ctx do
    html = publish_window(ctx)
    assert html =~ "Publish v1"
    assert html =~ "No run is in flight. New runs use v1 at once."
    assert html =~ "never edited after it is published"

    tried(ctx)

    {:ok, _live} =
      MishkaAutomation.go_live(ctx.workflow, %{note: "One"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert publish_window(ctx) =~ "One run is in flight. It finishes on v1. New runs use v2."
  end

  test "the in-flight line counts the runs that finish on the live version" do
    assert FormWindow.Publish.flight(0, %{live: nil, next: 1}) =~ "New runs use v1 at once"

    assert FormWindow.Publish.flight(3, %{live: 2, next: 3}) ==
             "3 runs are in flight. They finish on v2. New runs use v3."
  end

  defp publish_window(ctx) do
    render_component(FormWindow.Publish,
      id: "publish",
      session: %{resource_id: ctx.workflow.id},
      current_user: ctx.admin
    )
  end
end
