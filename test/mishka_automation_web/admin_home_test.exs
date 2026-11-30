# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AdminHomeTest do
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  setup :serve_localhost!

  test "the sidebar entry opens the Automation dashboard for an admin", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation")

    assert has_element?(view, "[data-testid=automation-home]")
  end

  test "the entry is one link under Plugins, and every page is gated by it" do
    assert [%{key: "automation", group: "plugins", path: "/admin/dashboard/automation"}] =
             MishkaAutomationWeb.SidebarMenu.items()

    for {:live, path, module, _action} <- MishkaAutomationWeb.Routes.routes(:admin) do
      assert Enum.any?(
               MishkaAutomationWeb.SidebarMenu.items(),
               &(&1.module == module and &1.path == "/admin/dashboard" <> path)
             )
    end
  end
end
