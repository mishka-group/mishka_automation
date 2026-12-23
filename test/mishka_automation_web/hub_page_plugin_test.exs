# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubPagePluginTest do
  @moduledoc """
  The MCP hub pages are plugin slots (#181, #182): an outside extension's section on
  `automation.hub` and its tab on `automation.hub.client` are drawn for a master and a site admin
  with the page's context and record, a plugin on `"hub:sections"` hides or reorders the
  hub's own sections, and one on `"dashboard:page_parts"` adds, hides and moves a tab of one MCP
  (#188). Written with the kit an extension uses (`MishkaAutomation.Test.HubPageCase`).
  """
  use MishkaAutomation.Test.HubPageCase, plugin: MishkaAutomation.Test.Hooks.HubSection

  alias MishkaAutomation.Test.Hooks.{HubMcpTabs, HubSectionsHidden}
  alias MishkaAutomation.Test.Hub

  test "an outside section is on the hub, with the reader and the site", ctx do
    for {conn, person} <- [{ctx.master_conn, ctx.master}, {ctx.site_admin_conn, ctx.site_admin}] do
      {:ok, view, _html} = open_hub(conn)

      assert has_element?(view, "[data-testid=test-orders-section]", to_string(person.email))
      assert has_element?(view, "[data-testid=test-orders-section]", ctx.site.id)
    end
  end

  test "an outside tab is on one client, given the client", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "orders")
    assert has_element?(view, "[data-testid=test-orders-tab]", "Orders of ci-read")
  end

  test "an outside part is on one tool's page, given the tool", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_hub(conn, :tool, "nothing:here:at_all")

      assert has_element?(
               view,
               "[data-testid=test-tool-orders]",
               "Orders that called nothing:here:at_all"
             )
    end
  end

  test "a plugin on hub:sections hides a section and moves another first", ctx do
    :ok = plug_in("hub:sections", HubSectionsHidden)
    {:ok, view, html} = open_hub(ctx.site_admin_conn)

    refute has_element?(view, "[data-testid=hub-servers]")
    {calls, _rest} = :binary.match(html, "data-testid=\"hub-section-automation.hub.calls\"")
    {address, _rest} = :binary.match(html, "data-testid=\"hub-section-automation.hub.address\"")
    assert calls < address
  end

  test "a plugin adds a tab to one MCP, hides one and moves another first", ctx do
    Hub.hub_mcp!(
      key: "shop",
      name: "Shop helper",
      tools: ["workflows.read"],
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "shop")
    assert tabs(view) == ~w(tools rules people keys calls connect)

    :ok = plug_in("dashboard:page_parts", HubMcpTabs)

    for {conn, person} <- [{ctx.master_conn, ctx.master}, {ctx.site_admin_conn, ctx.site_admin}] do
      {:ok, view, _html} = open_hub(conn, :mcp, "shop")
      assert tabs(view) == ~w(connect tools people orders keys calls)
      assert has_element?(view, "[data-testid=hub-connect]")

      {:ok, view, _html} = open_hub(conn, :mcp, "shop", tab: "orders")

      assert has_element?(
               view,
               "[data-testid=test-mcp-orders]",
               "Orders made through Shop helper, for #{person.email}"
             )

      # The hidden tab's address opens the first tab there is.
      {:ok, view, _html} = open_hub(conn, :mcp, "shop", tab: "rules")
      assert has_element?(view, "[data-testid=hub-connect]")
    end
  end

  # The tabs' keys in the order they are drawn.
  defp tabs(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[role=tablist] > [data-testid^=record-tabs-]")
    |> LazyHTML.attribute("data-testid")
    |> Enum.map(&String.replace_prefix(&1, "record-tabs-", ""))
  end
end
