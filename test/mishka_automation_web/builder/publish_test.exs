# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PublishTest do
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.Builder.{Publish, RollBack}
  alias MishkaAutomation.Workflow
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Builder.{Document, PublishRail}
  alias MishkaCmsBuilder.Graph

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

  test "the Publish form is refused while the draft's to-do list has an open item", ctx do
    assert {:error, error} =
             make(Publish, :publish, %{workflow_id: ctx.workflow.id, note: "First"}, ctx.admin)

    assert Exception.message(error) =~ "Finish the open things first, then publish it."

    workflow = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
    assert workflow.state == :draft and is_nil(workflow.live_version_id)
  end

  test "the Publish form publishes the draft as the next version, what changed kept", ctx do
    tried(ctx)

    assert {:ok, %{number: 1, said: said}} =
             make(Publish, :publish, %{workflow_id: ctx.workflow.id, note: "First"}, ctx.admin)

    assert said =~ "v1 is live"

    workflow =
      Ash.get!(Workflow, ctx.workflow.id,
        actor: ctx.admin,
        tenant: ctx.site.id,
        load: [:live_version]
      )

    assert %{number: 1, note: "First"} = workflow.live_version
  end

  test "what changed is needed, and at most 160 characters", ctx do
    assert {:error, _} =
             make(Publish, :publish, %{workflow_id: ctx.workflow.id, note: ""}, ctx.admin)

    assert {:error, _} =
             make(
               Publish,
               :publish,
               %{workflow_id: ctx.workflow.id, note: String.duplicate("a", 161)},
               ctx.admin
             )
  end

  test "rolling back asks why and publishes the old version again as a new one", ctx do
    tried(ctx)
    {:ok, _} = make(Publish, :publish, %{workflow_id: ctx.workflow.id, note: "One"}, ctx.admin)
    {:ok, _} = make(Publish, :publish, %{workflow_id: ctx.workflow.id, note: "Two"}, ctx.admin)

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

  test "the Publish tab is the checks and one button that asks the builder to publish", ctx do
    {:ok, %{document: graph}} = Document.load(%{id: ctx.workflow.id, actor: ctx.admin})

    html =
      render_component(PublishRail,
        id: "publish",
        session: %{document: graph, resource_id: ctx.workflow.id},
        current_user: ctx.admin
      )

    assert html =~ "Before you publish v1"
    assert html =~ ~s(phx-click="stage_publish")
    refute html =~ "version-row"
    refute html =~ "roll-back"
  end

  test "the checks read the draft: an outside step with nobody asked is a warning" do
    {:ok, graph} =
      Graph.builder(%{
        containers: [%{id: "work", label: "Work"}],
        nodes: [%{id: "fetch", container: "work", type: "http", label: "Fetch"}]
      })

    refute Enum.find(PublishRail.checks(graph, []), &(&1.title =~ "outside action")).ok?

    person = %Graph.Node{id: "ok", container: "work", type: "approval", label: "Ok"}

    assert Enum.find(
             PublishRail.checks(%{graph | nodes: graph.nodes ++ [person]}, []),
             &(&1.title =~ "outside action")
           ).ok?

    assert %{ok?: false, sub: "Set the address."} =
             hd(PublishRail.checks(graph, [%{message: "Set the address.", node: "fetch"}]))
  end
end
