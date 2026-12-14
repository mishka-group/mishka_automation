# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubGroupOffPageTest do
  @moduledoc """
  Turn off and Turn on of a built-in MCP on the hub page and on its own page (#198): it asks
  first and names the keys that wait, the card stays muted and Off with Turn on, the MCP page says
  Off and makes no key, a master turns it off for one picked site or for every site, a holder of
  the hub without its manage area sees no button and is refused, and a second open hub page
  follows at once. A built-in MCP has no Delete anywhere.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Settings
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Factory
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  setup %{site: site} do
    on_exit(fn ->
      for key <- ~w(all read content dev account),
          site_id <- [nil, site.id],
          do: SettingsState.delete(site_id, Settings.group_off_key(key))
    end)
  end

  defp card(key), do: "[data-testid=hub-group-#{key}]"

  defp settled(views, fun) do
    ref = watch_telemetry([LivePage.settled_event()])
    result = fun.()

    for view <- views do
      assert_receive {_event, ^ref, _measurements, _metadata}
      render_async(view)
    end

    result
  end

  defp confirm(view), do: render_submit(view, "question_confirm", %{})

  describe "the hub page" do
    test "a site admin turns a card off after the question, it stays muted with Turn on, and on again",
         ctx do
      hub_key!(ctx, name: "content-key", group: "content")
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(view, card("content") <> "[data-state=on]")
      assert has_element?(view, card("content") <> " [data-testid=hub-group-built-in-note]")
      refute render(view) =~ "hub-group-delete"

      view |> element(card("content") <> " [data-testid=hub-group-turn-off]") |> render_click()
      assert render(view) =~ "1 live key or sign-in waits"
      refute Settings.group_off?("content", ctx.site.id)

      settled([view], fn -> confirm(view) end)

      assert Settings.group_off?("content", ctx.site.id)
      assert has_element?(view, card("content") <> "[data-state=off]")
      assert has_element?(view, card("content") <> " [data-testid=hub-group-off]", "Off")
      assert has_element?(view, card("content") <> " [data-testid=hub-group-off-note]")
      assert has_element?(view, card("content") <> " [data-testid=hub-group-turn-on]")

      settled([view], fn ->
        view |> element(card("content") <> " [data-testid=hub-group-turn-on]") |> render_click()
      end)

      refute Settings.group_off?("content", ctx.site.id)
      assert has_element?(view, card("content") <> "[data-state=on]")
    end

    test "a second open hub page hears the change and redraws the card", ctx do
      {:ok, one, _html} = open_hub(ctx.site_admin_conn)
      {:ok, two, _html} = open_hub(ctx.site_admin_conn)
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:settings:" <> ctx.site.id)
      site_id = ctx.site.id
      key = Settings.group_off_key("dev")

      one |> element(card("dev") <> " [data-testid=hub-group-turn-off]") |> render_click()

      settled([one, two], fn ->
        confirm(one)
        assert_receive {:automation_settings, ^site_id, ^key}
      end)

      assert has_element?(two, card("dev") <> "[data-state=off]")
      assert has_element?(two, card("dev") <> " [data-testid=hub-group-turn-on]")
    end

    test "a holder of the hub without its manage area sees no button, and the press is refused",
         ctx do
      reader =
        Factory.create_user_with_permissions!(
          ["admin:dashboard:automation:hub", "admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), reader))
      assert has_element?(view, card("dev"))
      refute has_element?(view, "[data-testid=hub-group-turn-off]")
      refute has_element?(view, "[data-testid=hub-group-built-in-note]")

      render_click(view, "hub_group_off", %{"key" => "dev"})
      assert render(view) =~ "You may not turn MCPs off or on here."
      refute Settings.group_off?("dev", ctx.site.id)
    end

    test "a master with a site picked turns it off for that site alone", ctx do
      other = Factory.create_site!()
      {:ok, view, _html} = open_hub(ctx.master_conn)

      view |> element(card("dev") <> " [data-testid=hub-group-turn-off]") |> render_click()
      settled([view], fn -> confirm(view) end)

      assert Settings.group_off?("dev", ctx.site.id)
      refute Settings.group_off?("dev", other.id)
      refute Settings.group_off?("dev", nil)
    end

    test "a master on All sites sees Pick a site, no invented numbers, and turns it off for every site",
         ctx do
      hub_key!(ctx, name: "dev-key", group: "dev")
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)

      assert has_element?(view, card("dev") <> " [data-testid=hub-group-pick-site]")
      refute has_element?(view, "[data-testid=hub-group-numbers]")
      assert has_element?(view, "[data-testid=hub-group-tokens]", "-token window, estimated")

      view |> element(card("dev") <> " [data-testid=hub-group-turn-off]") |> render_click()
      assert render(view) =~ "every site that does not set its own"
      refute render(view) =~ "live keys and sign-ins wait"

      settled([view], fn -> confirm(view) end)
      assert Settings.group_off?("dev", nil)
      assert Settings.group_off?("dev", ctx.site.id)
      assert has_element?(view, card("dev") <> "[data-state=off]")
    end
  end

  describe "the MCP's own page" do
    test "a site admin turns it off from the head: it says Off, makes no key, and turns on again",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "dev")

      assert has_element?(view, "[data-testid=hub-mcp-state][data-state=on]")
      assert has_element?(view, "[data-testid=hub-mcp-built-in-note]")
      assert has_element?(view, "[data-testid=hub-mcp-head-new_key]")
      refute has_element?(view, "[data-testid=hub-mcp-head-remove]")

      view |> element("[data-testid=hub-mcp-head-turn_off]") |> render_click()
      assert render(view) =~ "live keys and sign-ins wait"
      confirm(view)

      assert has_element?(view, "[data-testid=hub-mcp-state][data-state=off]")
      assert has_element?(view, "[data-testid=hub-mcp-head-turn_on]")
      refute has_element?(view, "[data-testid=hub-mcp-head-new_key]")

      view |> element("[data-testid=hub-mcp-head-turn_on]") |> render_click()
      assert has_element?(view, "[data-testid=hub-mcp-state][data-state=on]")
      refute Settings.group_off?("dev", ctx.site.id)
    end

    test "a master on All sites turns it off for every site; a holder without the manage area has no button",
         ctx do
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "dev")

      view |> element("[data-testid=hub-mcp-head-turn_off]") |> render_click()
      confirm(view)
      assert Settings.group_off?("dev", nil)
      assert has_element?(view, "[data-testid=hub-mcp-state][data-state=off]")

      reader =
        Factory.create_user_with_permissions!(
          ["admin:dashboard:automation:hub", "admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), reader), :mcp, "dev")
      refute has_element?(view, "[data-testid=hub-mcp-head-turn_on]")
      refute has_element?(view, "[data-testid=hub-mcp-head-turn_off]")
    end
  end
end
