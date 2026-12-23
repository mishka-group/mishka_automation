# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotsPagesTest do
  @moduledoc """
  The five pages of the bots and the chats (#38, #58 to #61) as far as they go today: who may open
  each, that a part that is not built says so, and that a platform an extension brings is listed
  and has its own page with no line of theirs.
  """

  # `plug_in/2` rebuilds a node-wide event, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  alias MishkaAutomation.Test.ChatPlatform
  alias MishkaAutomationWeb.{Routes, SidebarMenu}
  alias MishkaCmsCore.Accounts.AdminSite

  @bots "admin:dashboard:automation:bots"
  @channels "admin:dashboard:automation:channels"
  @chat "probe.chat"

  defp as(ctx, permissions) do
    permissions
    |> create_user_with_permissions!(site_id: ctx.site.id)
    |> then(&log_in(build_conn_for_host(), &1))
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp later(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-role=later]")
    |> Enum.flat_map(&LazyHTML.attribute(&1, "data-testid"))
  end

  test "Bots says which parts are not built, and lists the platforms that are installed", ctx do
    view = ctx |> as([@bots]) |> open(Routes.bots_path())

    assert later(view) == ["bots-later-teams"]
    refute has_element?(view, "[data-testid=bots-new]")
    refute has_element?(view, "[data-testid=channels-platforms-none]")
    assert has_element?(view, "[data-testid=channels-platform][data-platform=practice]")
    refute has_element?(view, "[data-testid=channels-platform][data-platform='#{@chat}']")
  end

  test "a platform an extension brings is listed, with a page and its connect page", ctx do
    :ok = plug_in(:platforms, ChatPlatform.Hook)
    conn = as(ctx, [@bots, @channels <> ":write"])
    view = open(conn, Routes.bots_path())

    {:ok, page, _html} =
      view
      |> element("[data-testid=channels-platform][data-platform='#{@chat}']")
      |> render_click()
      |> follow_redirect(conn, Routes.channel_path(@chat))

    assert has_element?(page, "[data-testid=channel-none]", "No account is connected")
    assert has_element?(page, "[data-testid=channel-listens]", "It calls an address of this site")
    assert has_element?(page, "[data-testid=channel-hears]", "Its buttons")
    refute has_element?(page, "[data-testid=channel-hears]", "Commands")
    assert later(page) == ["channel-later-rooms", "channel-later-log"]

    {:ok, connect, _html} =
      page
      |> element("[data-testid=channel-connect]")
      |> render_click()
      |> follow_redirect(conn, Routes.channel_connect_path(@chat))

    assert later(connect) == []
    assert has_element?(connect, "[data-testid=connect-step][data-at=now]")
  end

  test "an address that names nothing says so, with the way back", ctx do
    conn = as(ctx, ["admin:dashboard:automation:*"])

    for {path, testid} <- [
          {Routes.bot_path(Ash.UUID.generate()), "bot-not-here"},
          {Routes.team_path("desk"), "team-not-here"},
          {Routes.channel_path("nobody.has_it"), "channel-not-here"},
          {Routes.channel_connect_path("nobody.has_it"), "channel-not-here"}
        ] do
      view = open(conn, path)
      back = Routes.bots_path()
      assert has_element?(view, "[data-testid=#{testid}]")
      assert has_element?(view, "[data-testid=#{testid}-back][href='#{back}']")
    end
  end

  test "each page opens with its own permission alone", ctx do
    :ok = plug_in(:platforms, ChatPlatform.Hook)
    {bots, channel} = {Routes.bots_path(), Routes.channel_path(@chat)}
    {bot, connect} = {Routes.bot_path("desk"), Routes.channel_connect_path(@chat)}

    for {permissions, opens, closed} <- [
          {[@bots], [bots, bot], [channel, connect]},
          {[@channels], [bots, channel], [bot, connect]},
          {[@channels <> ":write"], [bots, channel, connect], [bot]},
          {["admin:dashboard:automation:workflow"], [], [bots, bot, channel, connect]}
        ] do
      conn = as(ctx, permissions)
      for path <- opens, do: assert({:ok, _view, _html} = live(conn, path))
      for path <- closed, do: assert({:error, {_redirect, _to}} = live(conn, path))
    end

    refute ctx
           |> as([@channels])
           |> open(channel)
           |> has_element?("[data-testid=channel-connect]")
  end

  test "a master picks a site before an account is spoken of", ctx do
    :ok = plug_in(:platforms, ChatPlatform.Hook)
    master = create_user_with_permissions!(["*"])
    everywhere = log_in(build_conn_for_host(), master)

    # Whoever only connects chats sees the platforms, and no bot.
    chats = ctx |> as([@channels]) |> open(Routes.bots_path())
    refute has_element?(chats, "[data-testid=bots-tiles]")
    refute has_element?(chats, "[data-testid=bots-search]")

    for path <- [Routes.channel_path(@chat), Routes.channel_connect_path(@chat)],
        do: assert(everywhere |> open(path) |> has_element?("[data-testid=channel-pick-site]"))

    :ok = AdminSite.keep(master, ctx.site.id)
    page = open(everywhere, Routes.channel_path(@chat))
    refute has_element?(page, "[data-testid=channel-pick-site]")
    assert has_element?(page, "[data-testid=channel-none]")
  end

  test "Bots is one entry of the menu, and the other four keep it marked" do
    %{items: items} = MishkaInstaller.Event.Hook.call("sidebar:menus", %{items: []})
    ours = Enum.filter(items, &(&1.key == "automation.bots" or &1.mark == "automation.bots"))

    assert [%{key: "automation.bots", nav: true, parent: "automation"} | others] = ours

    assert Enum.map(others, &{&1.key, &1.nav}) == [
             {"automation.bot", false},
             {"automation.team", false},
             {"automation.channel", false},
             {"automation.channel.connect", false},
             {"automation.channel.practice", false}
           ]

    assert SidebarMenu.permissions("automation.channel.connect") == [@channels <> ":write"]
  end
end
