# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubClosedSiteTest do
  @moduledoc """
  A site without the MCP hub (`MishkaAutomation.Hub.Auth.closed_reason/1`) still opens the hub page,
  says why with a link to the Overview, offers no New key or New MCP, and does not claim its
  servers answer; once Automation is on again, both buttons are back.
  """
  # Switching Automation off writes the site's settings, which every test of the node reads.
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.Settings.Switch

  @makes ~w(automation.hub.new_key automation.hub.new_mcp)

  test "why a site has no hub: not set up, or its own switch off" do
    site = create_site!()
    assert Auth.closed_reason(site.id) == :not_installed
    refute Auth.open?(site.id)
  end

  test "with Automation off the hub page says so and offers nothing to make, then both come back",
       ctx do
    {:ok, _why} = Switch.off(ctx.master, ctx.site.id, "Moving")
    assert Auth.closed_reason(ctx.site.id) == :switched_off

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)

    assert has_element?(view, "[data-testid=hub-closed] [data-reason=switched_off]")
    assert has_element?(view, "[data-testid=hub-closed-overview][href$='/automation']")
    for key <- @makes, do: refute(has_element?(view, "[data-testid='hub-head-#{key}']"))
    refute has_element?(view, "[data-testid=hub-mcp-new]")
    assert has_element?(view, "[data-testid=hub-address-health][data-answer='0']")
    refute has_element?(view, "[data-testid=hub-address-health]", "servers answer")

    render_click(view, "hub_mcp_new", %{})
    refute has_element?(view, "#hub-mcp-window")

    :ok = Switch.on(ctx.master, ctx.site.id)
    assert Auth.closed_reason(ctx.site.id) == nil

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)

    refute has_element?(view, "[data-testid=hub-closed]")
    for key <- @makes, do: assert(has_element?(view, "[data-testid='hub-head-#{key}']"))
    assert has_element?(view, "[data-testid=hub-mcp-new]")
    assert has_element?(view, "[data-testid=hub-address-health]", "servers answer")
  end
end
