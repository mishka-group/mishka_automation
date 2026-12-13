# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.OverviewSetupTest do
  @moduledoc """
  Setting Automation up from the Overview (the core's `ExtensionInstallerPanel`): a site not set
  up shows the "Not set up" badge, which opens the installer, and installing writes the permission
  names and marks the site, with no page, block or header link for its visitors. Every agent key
  is made on the MCP hub's dashboard pages (owner, 2026-12-13), so the hub page has no button or
  card for a visitor's own agent access.
  """
  use MishkaAutomation.Test.HubPageCase

  require Ash.Query

  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Page

  defp other_site!(ctx) do
    other = create_site!()
    :ok = AdminSite.keep(ctx.master, other.id)
    other
  end

  describe "a site not set up" do
    test "shows the badge, which opens the installer, and installing writes no visitor page",
         ctx do
      other = other_site!(ctx)
      refute Extensions.installed?(other.id, :mishka_automation)

      {:ok, view, _html} = live(ctx.master_conn, "/admin/dashboard/automation")
      assert has_element?(view, "[data-testid=automation-home]")
      refute has_element?(view, "#automation-kit-upgrade-open")

      view |> element("#automation-provision-badge") |> render_click()
      assert has_element?(view, "#automation-provision-first-run")

      view
      |> form("#automation-provision-form", %{"site_id" => other.id})
      |> render_submit()

      assert Extensions.installed?(other.id, :mishka_automation)

      assert Page
             |> Ash.Query.filter(section == "mishka_automation")
             |> Ash.read!(authorize?: false, tenant: other.id) == []
    end

    test "on a phone the badge sits in a row of its own and opens the installer", ctx do
      other_site!(ctx)

      {:ok, view, _html} = live(ctx.master_conn, "/admin/dashboard/automation")
      row = "[data-testid=automation-home] > [data-testid=home-phone-actions]"

      assert has_element?(view, "#{row} #automation-provision-phone-badge")
      refute has_element?(view, "#automation-kit-upgrade-phone-open")

      view |> element("#automation-provision-phone-badge") |> render_click()
      assert has_element?(view, "#automation-provision-first-run")
    end
  end

  test "a set-up site offers no badge, no Doctor and no phone row", ctx do
    {:ok, view, _html} = live(ctx.master_conn, "/admin/dashboard/automation")

    refute has_element?(view, "#automation-provision-badge")
    refute has_element?(view, "#automation-kit-upgrade-open")
    refute has_element?(view, "[data-testid=home-phone-actions]")
  end

  test "someone who may not set Automation up is offered none of it", ctx do
    {:ok, view, _html} = live(ctx.site_admin_conn, "/admin/dashboard/automation")

    refute has_element?(view, "#automation-provision-badge")
    refute has_element?(view, "#automation-provision-form")
    refute has_element?(view, "[data-testid=home-phone-actions]")
  end

  test "the hub page has no button or card for a visitor's own agent access", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, html} = open_hub(conn)

      assert has_element?(view, "[data-testid=hub-head-automation\\.hub\\.new_key]")
      refute has_element?(view, "[data-testid=hub-head-automation\\.hub\\.own_access]")
      refute has_element?(view, "[data-testid=hub-agent-access]")
      refute html =~ "Your own agent access"
      refute html =~ "/account/agent-access"
    end
  end
end
