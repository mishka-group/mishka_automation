# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubPageNumbersTest do
  @moduledoc """
  The hub pages draw only what the database holds (#199): an MCP's Tools tab counts each tool's
  calls today and its People tab each person's, a client says how many tools it sees, an
  unreachable server how many workflow steps call its tools, and a master on All sites sees "—"
  where the numbers are per site; for a site admin and a master.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, HubServer}
  alias MishkaAutomation.Test.Hub
  alias MishkaCmsCore.Accounts.AdminSite

  defp call!(site_id, attrs) do
    Ash.Seed.seed!(
      HubCall,
      Map.merge(
        %{site_id: site_id, group: "dev", tool: "workflows.read", outcome: :ok},
        Map.new(attrs)
      )
    )
  end

  defp tool_calls(view, tool) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(
      ~s([data-testid=hub-mcp-tool][data-tool="#{tool}"] [data-testid=hub-mcp-tool-calls])
    )
    |> LazyHTML.attribute("data-calls")
  end

  defp page_with(view, tool) do
    case has_element?(view, ~s([data-testid=hub-mcp-tool][data-tool="#{tool}"])) do
      true ->
        render_async(view)
        view

      false ->
        view |> element("[data-testid=hub-mcp-tools-next]:not([disabled])") |> render_click()
        page_with(view, tool)
    end
  end

  test "an MCP's Tools tab counts each tool's calls today on its site, and All sites says —",
       ctx do
    other = create_site!()
    call!(ctx.site.id, tool: "workflows.read")
    call!(ctx.site.id, tool: "workflows.read")
    call!(ctx.site.id, tool: "workflows.read", group: "read")
    call!(other.id, tool: "workflows.read")

    for conn <- [ctx.site_admin_conn, ctx.master_conn],
        {tool, calls} <- [{"workflows.read", ["2"]}, {"runs.read", ["0"]}] do
      {:ok, view, _html} = open_hub(conn, :mcp, "dev")
      assert view |> page_with(tool) |> tool_calls(tool) == calls
    end

    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "dev")
    assert view |> page_with("workflows.read") |> tool_calls("workflows.read") == []
    assert has_element?(view, "[data-testid=hub-mcp-tool-calls]", "—")
  end

  test "a made MCP's People tab counts each listed person's calls on it today", ctx do
    mcp =
      Hub.hub_mcp!(
        key: "shop",
        name: "Shop helper",
        access: :people,
        tools: ["workflows.read"],
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

    Hub.hub_mcp_person!(mcp, ctx.site_admin, actor: ctx.site_admin)
    call!(ctx.site.id, group: "shop", user_id: ctx.site_admin.id)
    call!(ctx.site.id, group: "shop", user_id: ctx.site_admin.id)
    call!(ctx.site.id, group: "dev", user_id: ctx.site_admin.id)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")
    render_async(view)

    assert has_element?(
             view,
             ~s([data-testid=hub-mcp-person][data-user="#{ctx.site_admin.id}"] [data-testid=hub-mcp-person-calls][data-calls="2"])
           )
  end

  test "a client says how many tools it sees on its next call", ctx do
    seen = Facts.tools_seen(ctx.key)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :client, ctx.key)
      assert has_element?(view, "[data-testid=hub-client-number-sees]", to_string(seen))
    end

    Ash.Seed.update!(ctx.key, %{revoked_at: DateTime.utc_now()})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
    assert has_element?(view, "[data-testid=hub-client-number-sees]", "it cannot connect now")
  end

  test "an unreachable server's banners, on its page and the hub's, count the steps that call it",
       ctx do
    project =
      MishkaAutomation.Test.Factory.create_project!(%{name: "Ops"},
        actor: ctx.master,
        tenant: ctx.site.id
      )

    draft = %{
      "meta" => %{"name" => "Uses the tracker"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "find",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Find",
          "settings" => %{"tool" => "outside:tracker:list", "args" => %{}}
        }
      ]
    }

    MishkaAutomation.Test.Factory.create_workflow!(%{project_id: project.id, draft: draft},
      actor: ctx.master,
      tenant: ctx.site.id
    )

    down =
      Ash.Seed.seed!(HubServer, %{
        site_id: ctx.site.id,
        name: "Tracker",
        url: "https://tracker.example.com/mcp",
        auth: "oauth",
        prefix: "tracker",
        health: :unreachable,
        failures: 3,
        tools: [%{"name" => "list"}]
      })

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :server, down)
      assert has_element?(view, "[data-testid=hub-server-waiting][data-steps='1']")

      {:ok, hub, _html} = open_hub(conn, :hub)
      render_async(hub)

      assert has_element?(
               hub,
               "[data-testid=hub-down-banner] [data-testid=hub-down-waiting][data-steps='1']",
               "calls its tools and fails until it answers"
             )
    end
  end
end
