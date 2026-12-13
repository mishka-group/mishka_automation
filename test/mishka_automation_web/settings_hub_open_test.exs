# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsHubOpenTest do
  @moduledoc """
  The MCPs without sign-in part of the Settings page (#188 stage 7): a master picks the sites by
  name with a why and keeps the ceilings, each save one line of the activity log; a site admin
  reads whether the site may and the ceilings, and cannot save either, a forged save included.
  """
  # serve_localhost!/1 caches the master site for the whole node; the settings cache is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Hub.{Open, OpenLimits}
  alias MishkaAutomation.Settings.{OpenLimitsForm, SitesForm}
  alias MishkaAutomation.ToolChange

  @path "/admin/dashboard/automation/settings?section=hub_open"
  @picker "[data-testid=settings-hub-open-sites] [id^=multi-select-hub-open-sites][id$=-site_ids]"

  setup :serve_localhost!

  setup %{site: site} do
    MishkaCmsCore.Settings.put(Open.sites_key(), [])
    on_exit(fn -> MishkaCmsCore.Settings.put(Open.sites_key(), []) end)

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{admin: admin, site_conn: log_in(build_conn_for_host(), admin)}
  end

  defp open(conn) do
    {:ok, view, _html} = live(conn, @path)
    render_async(view)
    view
  end

  defp settled(view) do
    render(view)
    render(view)
    render(view)
  end

  defp pick(view, site) do
    view
    |> element(@picker)
    |> render_hook("relation_toggle", %{
      "filter" => "site_ids",
      "id" => site.id,
      "label" => site.name
    })

    settled(view)
  end

  defp lines,
    do:
      ToolChange
      |> Ash.Query.filter(kind == :open_sites)
      |> Ash.read!(authorize?: false)

  test "a master picks a site with a why, and saves it as one line of the log", ctx do
    view = open(ctx.conn)
    refute Open.site?(ctx.site.id)

    pick(view, ctx.site)
    assert has_element?(view, "[data-testid=settings-hub-open-dirty]")

    view
    |> form("[data-testid=settings-hub-open-sites] form", %{
      "form" => %{"reason" => "The docs are public"}
    })
    |> render_submit()

    settled(view)
    assert Open.site?(ctx.site.id)
    assert [%{reason: "The docs are public", to: "1"}] = lines()
    assert has_element?(view, "[data-testid=settings-hub-open-sites]", "One site may")
  end

  test "a master who adds a site with no why saves nothing", ctx do
    view = open(ctx.conn)
    pick(view, ctx.site)
    view |> form("[data-testid=settings-hub-open-sites] form") |> render_submit()
    settled(view)

    refute Open.site?(ctx.site.id)
    assert lines() == []
  end

  test "a master keeps the ceilings, and a site admin reads them", ctx do
    view = open(ctx.conn)

    view
    |> form("[data-testid=settings-hub-open-limits] form", %{
      "form" => %{"each_most" => "30", "reason" => "Less"}
    })
    |> render_submit()

    settled(view)
    assert OpenLimits.ceilings(ctx.site.id).each_most == 30

    site_view = open(ctx.site_conn)
    refute has_element?(site_view, "[data-testid=settings-hub-open-limits] form")
    assert has_element?(site_view, "[data-testid=settings-hub-open-limits]", "30")

    MishkaAutomation.set_hub_open_limits(%{}, "Back", actor: master!())
  end

  test "a site admin reads that a master chooses, and has no form", ctx do
    view = open(ctx.site_conn)

    assert has_element?(view, "[data-testid=settings-hub-open-sites]", "Off for this site")
    assert has_element?(view, "[data-testid=settings-hub-open-master-only]")
    refute has_element?(view, "[data-testid=settings-hub-open-sites] form")
  end

  test "a change in another tab shows at once", ctx do
    view = open(ctx.site_conn)
    assert has_element?(view, "[data-testid=settings-hub-open-sites]", "Off for this site")

    assert {:ok, _line} =
             MishkaAutomation.open_hub_sites([ctx.site.id | Open.sites()], "Public",
               actor: master!()
             )

    settled(view)

    assert has_element?(view, "[data-testid=settings-hub-open-sites]", "This site may")
  end

  test "a site admin's forged save of either is refused", ctx do
    for {resource, params} <- [
          {SitesForm, %{list: "hub_open", site_ids: [ctx.site.id], reason: "Mine"}},
          {OpenLimitsForm, %{each_most: 1000}}
        ] do
      assert {:error, %Ash.Error.Forbidden{}} =
               resource
               |> Ash.Changeset.for_create(:save, params, actor: ctx.admin, authorize?: false)
               |> Ash.create()
    end

    refute Open.site?(ctx.site.id)
  end

  test "the CMS's own settings page draws none of them" do
    keys = [Open.sites_key() | Map.values(OpenLimits.keys())]

    for d <- MishkaAutomation.Hooks.AutomationSettings.definitions(),
        d.key in keys,
        do: refute(MishkaCmsCore.Settings.visible?(d, %{}))
  end

  defp master! do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter_input(%{email: "boss@example.com"})
    |> Ash.read_one!(authorize?: false)
  end
end
