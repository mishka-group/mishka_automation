# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubGroupOffPageTest do
  @moduledoc """
  Turn off and Turn on of a built-in MCP on the hub page and on its own page (#198): it asks
  first and names the keys that wait, the card stays muted and Off with Turn on, the MCP page says
  Off and makes no key, a master turns it off for one picked site or for every site, a holder of
  the hub without its manage area sees no button and is refused, and a second open hub page
  follows at once. A built-in MCP has no Delete anywhere. The MCP new keys start on
  (`automation.hub.key_group`, `read` unless set) has no Turn off, on the card or on its page, for
  a site admin, a master on a site and a master on All sites: a line says it stays on, and the
  refusal on the server stays. The card is one layout for a phone and a desktop, so one test holds
  for both.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Events
  alias MishkaAutomation.Hub.Settings
  alias MishkaAutomation.Test.Hooks.HubPathGroup
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Factory
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  setup %{site: site} do
    on_exit(fn ->
      for key <- ~w(all read content dev account),
          site_id <- [nil, site.id],
          do: SettingsState.delete(site_id, Settings.group_off_key(key))

      for site_id <- [nil, site.id],
          do: SettingsState.delete(site_id, Settings.keys().key_group)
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

    test "a master on All sites sees every site's people and calls, and turns it off for every site",
         ctx do
      hub_key!(ctx, name: "dev-key", group: "dev")
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)

      render_async(view)
      refute has_element?(view, "[data-testid=hub-group-pick-site]")

      assert has_element?(
               view,
               card("dev") <> " [data-testid=hub-group-numbers][data-people='1']"
             )

      assert has_element?(view, "[data-testid=hub-group-tokens]", "-token window (estimated)")

      view |> element(card("dev") <> " [data-testid=hub-group-turn-off]") |> render_click()
      assert render(view) =~ "every site that does not set its own"
      refute render(view) =~ "live keys and sign-ins wait"

      settled([view], fn -> confirm(view) end)
      assert Settings.group_off?("dev", nil)
      assert Settings.group_off?("dev", ctx.site.id)
      assert has_element?(view, card("dev") <> "[data-state=off]")
    end
  end

  describe "a built-in MCP whose address is not its key" do
    setup do
      :ok = plug_in(Events.hub_groups(), HubPathGroup, %{priority: 60})
      on_exit(fn -> SettingsState.delete(nil, Settings.group_off_key("shop_desk")) end)
    end

    defp asked(view), do: view |> render() |> String.replace(["\u2068", "\u2069"], "")

    defp card_path(view) do
      view
      |> element(card("shop_desk"))
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> then(&Regex.run(~r{/mcp/[a-z0-9_-]+}, &1))
      |> hd()
    end

    test "its page opens by its address as well as by its key", ctx do
      for at <- ["shop_desk", "shop-desk"] do
        {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, at)
        assert has_element?(view, "h1", "Shop desk")
      end
    end

    test "its Turn off names the card's address, on one site and on All sites", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert card_path(view) == "/mcp/shop-desk"

      view |> element(card("shop_desk") <> " [data-testid=hub-group-turn-off]") |> render_click()
      assert asked(view) =~ card_path(view) <> " stops answering at once"
      refute asked(view) =~ "/mcp/shop_desk"

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)

      view |> element(card("shop_desk") <> " [data-testid=hub-group-turn-off]") |> render_click()
      assert asked(view) =~ "/mcp/shop-desk stops answering at once"
      refute asked(view) =~ "/mcp/shop_desk"
    end
  end

  describe "the cards' footers" do
    defp class_of(node), do: node |> LazyHTML.attribute("class") |> hd()

    test "every card's footer is a row of the cards' grid, as tall with Turn off as without",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      doc = view |> render() |> LazyHTML.from_fragment()

      for key <- ~w(read content dev account) do
        card = LazyHTML.query(doc, card(key))
        assert class_of(card) =~ "grid-rows-subgrid"
        assert class_of(card) =~ "row-span-3"

        footer = LazyHTML.query(card, "[data-testid=hub-group-footer]")
        assert class_of(footer) =~ "min-h-8"
        assert class_of(footer) =~ "max-[640px]:min-h-11"
      end

      assert has_element?(view, card("read") <> " [data-testid=hub-group-stays-on]")
      refute has_element?(view, card("read") <> " [data-testid=hub-group-turn-off]")
    end
  end

  describe "the MCP new keys start on" do
    defp stays_on(view), do: has_element?(view, "[data-testid=hub-group-stays-on]")

    defp only_stays_on?(view, key) do
      has_element?(view, card(key) <> " [data-testid=hub-group-stays-on]") and
        not has_element?(view, card(key) <> " [data-testid=hub-group-turn-off]") and
        not has_element?(view, card(key) <> " [data-testid=hub-group-built-in-note]")
    end

    defp others_turn_off?(view, key) do
      for other <- ~w(content dev account), other != key, reduce: true do
        all? ->
          all? and has_element?(view, card(other) <> " [data-testid=hub-group-turn-off]") and
            not has_element?(view, card(other) <> " [data-testid=hub-group-stays-on]")
      end
    end

    test "a site admin sees a line on its card in place of Turn off, the others still turn off",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert only_stays_on?(view, "read")
      assert others_turn_off?(view, "read")
      assert has_element?(view, card("read") <> " [data-testid=hub-group-stays-on]", "stays on")

      render_click(view, "hub_group_off", %{"key" => "read"})
      assert render(view) =~ "New keys start on this MCP"
      refute Settings.group_off?("read", ctx.site.id)
    end

    test "a master with a site picked sees the same", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)

      assert only_stays_on?(view, "read")
      assert others_turn_off?(view, "read")
    end

    test "a master on All sites sees the same, and the server still refuses", ctx do
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)

      assert only_stays_on?(view, "read")
      assert others_turn_off?(view, "read")

      render_click(view, "hub_group_off", %{"key" => "read"})
      refute Settings.group_off?("read", nil)
    end

    test "a holder without the manage area sees neither the button nor the line", ctx do
      reader =
        Factory.create_user_with_permissions!(
          ["admin:dashboard:automation:hub", "admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), reader))
      refute stays_on(view)
      refute has_element?(view, "[data-testid=hub-group-turn-off]")
    end

    test "picking another group moves the line and the button, on the page and on the MCP page",
         ctx do
      {:ok, _} =
        MishkaCmsCore.Settings.put(Settings.keys().key_group, "dev", site_id: ctx.site.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert only_stays_on?(view, "dev")
      assert has_element?(view, card("read") <> " [data-testid=hub-group-turn-off]")

      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :mcp, "dev")
      refute has_element?(page, "[data-testid=hub-mcp-head-turn_off]")
      assert has_element?(page, "[data-testid=hub-mcp-built-in-note]", "stays on")

      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :mcp, "read")
      assert has_element?(page, "[data-testid=hub-mcp-head-turn_off]")
      assert has_element?(page, "[data-testid=hub-mcp-built-in-note]", "turned off, not deleted")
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

    test "the page of the MCP new keys start on has no Turn off and says it stays on, for every kind of person",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "read")
      refute has_element?(view, "[data-testid=hub-mcp-head-turn_off]")
      assert has_element?(view, "[data-testid=hub-mcp-built-in-note]", "stays on")
      assert has_element?(view, "[data-testid=hub-mcp-head-new_key]")

      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "read")
      refute has_element?(view, "[data-testid=hub-mcp-head-turn_off]")

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "read")
      refute has_element?(view, "[data-testid=hub-mcp-head-turn_off]")
      assert has_element?(view, "[data-testid=hub-mcp-built-in-note]", "stays on")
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
