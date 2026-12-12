# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubPagePluginTest do
  @moduledoc """
  The MCP hub pages are plugin slots (#181, #182): an outside extension's section on
  `automation.hub` and its tab on `automation.hub.client` are drawn for a master and a site admin
  with the page's context and record, and a plugin on `"hub:sections"` hides or reorders the
  hub's own sections. Written with the kit an extension uses (`MishkaAutomation.Test.HubPageCase`).
  """
  use MishkaAutomation.Test.HubPageCase, plugin: MishkaAutomation.Test.Hooks.HubSection

  alias MishkaAutomation.Test.Hooks.HubSectionsHidden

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
end
