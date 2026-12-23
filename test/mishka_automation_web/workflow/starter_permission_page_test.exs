# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.StarterPermissionPageTest do
  @moduledoc """
  "Who starts it also needs" (#10) on the pages: the Settings tab offers the permissions the person
  holds and keeps the one picked, and a person who does not hold it reads why before the press, on
  the workflow's page, over the list's "Run now" and in a start of many.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaCmsCore.Accounts.Permission

  @path "/admin/dashboard/automation/workflows"
  @orders "admin:dashboard:shop:order"
  @label "#{@orders} (Seeing and changing orders)"
  @why "Starting this workflow also needs a CMS permission you do not hold: #{@label}. You can still try it in the sandbox."

  @draft %{
    "meta" => %{"name" => "Refund an order"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "said",
        "group" => "main",
        "type" => "flow.log",
        "name" => "Said",
        "settings" => %{"message" => "Hello"}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    Ash.Seed.seed!(Permission, %{name: @orders, description: "Seeing and changing orders."})
    Ash.Seed.seed!(Permission, %{name: "admin:dashboard:shop:refund", description: "Refunds."})
    automation = "admin:dashboard:automation:*"
    owner = create_user_with_permissions!([automation, @orders], site_id: site.id)
    without = create_user_with_permissions!([automation], site_id: site.id)
    project = create_project!(%{name: "Shop"}, actor: owner, tenant: site.id)
    ctx = %{owner: owner, without: without, project: project, site: site}
    Map.put(ctx, :workflow, workflow!(ctx))
  end

  defp workflow!(ctx),
    do: published_workflow!(%{project_id: ctx.project.id, draft: @draft}, as_owner(ctx))

  defp as_owner(ctx), do: [actor: ctx.owner, tenant: ctx.site.id]

  defp asks!(ctx),
    do:
      MishkaAutomation.update_workflow_settings!(
        ctx.workflow,
        %{starter_permission: @orders},
        as_owner(ctx)
      )

  defp open(user, path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
    render_async(view)
    render_async(view)
    view
  end

  defp page(ctx, query \\ ""), do: "#{@path}/#{ctx.workflow.id}#{query}"

  @field "[id^=search-select-workflow-settings][id$=-starter_permission]"

  defp pick(view, name) do
    view
    |> element(@field)
    |> render_hook("relation_select", %{
      "filter" => "starter_permission",
      "id" => name,
      "label" => name
    })
  end

  defp save(view),
    do: view |> form("[id^=workflow-settings] form") |> render_submit(%{"form" => %{}})

  test "a site admin picks one they hold, and a master any of them", ctx do
    view = open(ctx.owner, page(ctx, "?tab=settings"))

    offered =
      view
      |> element(@field)
      |> render_hook("relation_search", %{"filter" => "starter_permission", "value" => "shop"})

    assert offered =~ @orders
    refute offered =~ "shop:refund"

    pick(view, @orders)
    save(view)
    assert Ash.reload!(ctx.workflow, authorize?: false).starter_permission == @orders

    assert ctx.owner |> open(page(ctx, "?tab=settings")) |> render() =~
             "Seeing and changing orders"

    master = create_user_with_permissions!(["*"])
    view = open(master, page(ctx, "?tab=settings"))
    pick(view, "admin:dashboard:shop:refund")
    save(view)

    assert Ash.reload!(ctx.workflow, authorize?: false).starter_permission ==
             "admin:dashboard:shop:refund"
  end

  test "a person without it reads why before the press, and cannot press", ctx do
    asks!(ctx)
    view = open(ctx.without, page(ctx))
    assert has_element?(view, "[data-testid=run-refused]", words(@why))
    assert has_element?(view, "[data-testid=workflow-run-now][disabled]")
    assert has_element?(view, "[data-testid=workflow-phone-run-now][disabled]")

    view = open(ctx.owner, page(ctx))
    refute has_element?(view, "[data-testid=run-refused]")
    assert has_element?(view, "[data-testid=workflow-run-now]:not([disabled])")
  end

  test "the list's Run now says why, with the sandbox on", ctx do
    asks!(ctx)
    view = open(ctx.without, @path)
    send(view.pid, {:row_action, "run_now", %{"id" => ctx.workflow.id}})
    assert has_element?(view, "[data-testid=run-refused]", words(@why))
    assert has_element?(view, "input[name='form[sandbox]'][checked]")
  end

  test "a start of many leaves out those the person may not start", ctx do
    asks!(ctx)
    free = workflow!(ctx)
    view = open(ctx.without, @path)
    workflows = [ctx.workflow, free]

    send(view.pid, {:workflows_picked, :run_now, Enum.map(workflows, &reread(&1, ctx))})
    asked = unmarked(render(view))
    assert asked =~ "Run 1 workflow now?"

    assert asked =~
             "1 of the 2 needs a CMS permission you do not hold: #{@label}."

    send(view.pid, {:workflows_picked, :run_now, [reread(ctx.workflow, ctx)]})

    assert unmarked(render(view)) =~
             "Nothing can run. It needs a CMS permission you do not hold: #{@label}."
  end

  defp reread(workflow, ctx),
    do:
      MishkaAutomation.get_workflow!(workflow.id,
        actor: ctx.owner,
        tenant: ctx.site.id,
        load: [:shown_state, :run_count]
      )
end
