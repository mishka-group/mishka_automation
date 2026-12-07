# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowOriginTest do
  @moduledoc """
  "Made from <template>" (#113) on One workflow's page and on the builder's Workflow tab: a link to
  the template in the gallery while it is there, its stored name and no link once it is gone, and
  nothing, with no template read at all, for a workflow made by hand.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.WorkflowRail
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "meta" => %{"name" => "Call home"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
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

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Ops"}, opts)
    by_hand = create_workflow!(%{name: "By hand", project_id: project.id, draft: @draft}, opts)
    source = create_workflow!(%{name: "Source", project_id: project.id, draft: @draft}, opts)

    {:ok, template} =
      MishkaAutomation.save_template(%{workflow_id: source.id, name: "Home call"}, actor: admin)

    {:ok, made} =
      MishkaAutomation.create_from_template("saved." <> template.id, %{name: "Made one"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, opts: opts, by_hand: by_hand, template: template, made: made}
  end

  defp open(ctx, workflow) do
    {:ok, view, _html} = live(ctx.conn, Routes.workflow_path(workflow.id))
    view
  end

  defp open_workflow_tab(ctx, workflow) do
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})
    view
  end

  defp remove(ctx),
    do: :ok = MishkaAutomation.destroy_saved_template(ctx.template, actor: ctx.admin)

  test "the workflow's page links to the template it was made from", ctx do
    view = open(ctx, ctx.made)
    key = "saved." <> ctx.template.id

    assert has_element?(view, "[data-testid=workflow-made-from]", "Made from")
    assert has_element?(view, "[data-testid=workflow-made-from-link]", "Home call")

    assert has_element?(
             view,
             ~s([data-testid=workflow-made-from-link][href="#{Routes.templates_path(key)}"])
           )
  end

  test "once the template is removed the workflow says its stored name and links nowhere", ctx do
    remove(ctx)
    view = open(ctx, ctx.made)

    assert has_element?(view, "[data-testid=workflow-made-from]", "Made from")
    assert has_element?(view, "[data-testid=workflow-made-from-name]", "Home call")
    assert has_element?(view, "[data-testid=workflow-made-from]", "this template is gone")
    refute has_element?(view, "[data-testid=workflow-made-from-link]")
  end

  test "a workflow made by hand says nothing about a template", ctx do
    refute has_element?(open(ctx, ctx.by_hand), "[data-testid=workflow-made-from]")
  end

  test "the builder's Workflow tab says it too, with the link and then without", ctx do
    view = open_workflow_tab(ctx, ctx.made)
    assert has_element?(view, "[data-testid=workflow-rail-made-from-link]", "Home call")

    remove(ctx)
    view = open_workflow_tab(ctx, ctx.made)
    assert has_element?(view, "[data-testid=workflow-rail-made-from-name]", "Home call")
    refute has_element?(view, "[data-testid=workflow-rail-made-from-link]")

    view = open_workflow_tab(ctx, ctx.by_hand)
    assert has_element?(view, "[data-testid=workflow-rail]")
    refute has_element?(view, "[data-testid=workflow-rail-made-from]")
  end

  test "the Workflow tab reads one template for a workflow with a key and none without", ctx do
    session = fn key ->
      %{
        document:
          elem(MishkaCmsBuilder.Graph.builder(%{containers: [], nodes: [], edges: []}), 1),
        token: "t",
        resource_id: nil,
        meta: %{site_id: ctx.made.site_id, template_key: key},
        site_id: ctx.made.site_id
      }
    end

    render = fn key ->
      render_component(WorkflowRail,
        id: "workflow-rail",
        session: session.(key),
        current_user: ctx.admin
      )
    end

    {html, reads} = queries(fn -> render.("saved." <> ctx.template.id) end)
    assert html =~ "Home call"
    assert Enum.count(reads, &(&1 == "mishka_automation_saved_templates")) == 1

    {html, reads} = queries(fn -> render.(nil) end)
    refute html =~ "Made from"
    assert Enum.count(reads, &(&1 == "mishka_automation_saved_templates")) == 0
  end

  test "a template of a module is found too, and a workflow's name is stored beside its key",
       ctx do
    {:ok, from_module} = MishkaAutomation.create_from_template("watch_site", %{}, ctx.opts)
    assert from_module.draft["metadata"]["template_name"] == "Watch a site and tell a person"

    assert has_element?(
             open(ctx, from_module),
             "[data-testid=workflow-made-from-link]",
             "Watch a site and tell a person"
           )
  end
end
