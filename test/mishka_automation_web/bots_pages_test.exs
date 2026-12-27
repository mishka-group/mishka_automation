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

  defmodule Telegram do
    @moduledoc false
    use MishkaAutomation.Channels.Platform,
      key: "probe.telegram",
      label: "Telegram",
      summary: "The Telegram an extension brings.",
      settings: ChatPlatform.Settings,
      secrets: [:signing],
      makes: [:made],
      listens: [:webhook],
      hears: [:direct],
      text_limit: 20

    @impl true
    defdelegate verify(one, two), to: ChatPlatform

    @impl true
    defdelegate heard(one, two), to: ChatPlatform

    @impl true
    defdelegate guide(one), to: ChatPlatform

    @impl true
    defdelegate check(one), to: ChatPlatform

    @impl true
    defdelegate setup(one), to: ChatPlatform

    @impl true
    defdelegate teardown(one), to: ChatPlatform

    @impl true
    defdelegate handshake(one, two), to: ChatPlatform

    @impl true
    defdelegate render(one, two), to: ChatPlatform

    @impl true
    defdelegate send(one, two, three), to: ChatPlatform

    @impl true
    defdelegate link_hint(one, two), to: ChatPlatform

    defmodule Hook do
      @moduledoc false
      use MishkaInstaller.Event.Hook, event: "automation:channel:platforms", initial: %{}

      @impl true
      def call(%{modules: modules} = data),
        do: {:reply, %{data | modules: modules ++ [MishkaAutomationWeb.BotsPagesTest.Telegram]}}
    end
  end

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

    assert later(view) == []
    assert has_element?(view, "[data-testid=bots-teams-open] [data-testid=unbuilt]")
    refute has_element?(view, "[data-testid=bots-new]")
    refute has_element?(view, "[data-testid=channels-connect]")
    refute has_element?(view, "[data-testid=channels-connections]")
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

  test "a page nobody has begun has its address, its trail and its title, and nothing to press",
       ctx do
    conn = as(ctx, ["admin:dashboard:automation:*"])
    bots = open(conn, Routes.bots_path())
    settings = Routes.settings_path("connections")

    for {button, label} <- [{"bots-new-team", "New team"}, {"bots-evals", "Evals"}] do
      pale = "[data-testid=#{button}][disabled]"
      assert has_element?(bots, pale, label)
      assert has_element?(bots, pale, "Not built yet")
    end

    assert has_element?(bots, "a[data-testid=channels-connect]", "Connect a platform")
    assert has_element?(bots, "[data-testid=channels-connections][href='#{settings}']")

    {:ok, team, _html} =
      bots
      |> element("[data-testid=bots-teams-open]")
      |> render_click()
      |> follow_redirect(conn, Routes.teams_path())

    assert unbuilt(team) == {"Team", ["Automation", "Bots", "Team"], 0}
    assert unbuilt(open(conn, Routes.team_path("desk"))) == unbuilt(team)

    for {key, label} <- [
          {"telegram", "Telegram"},
          {"slack", "Slack"},
          {"discord", "Discord"},
          {"github", "GitHub"},
          {"x", "X"}
        ] do
      {:ok, page, _html} =
        conn
        |> open(Routes.bots_path())
        |> element("[data-testid=channels-planned][data-platform=#{key}]")
        |> render_click()
        |> follow_redirect(conn, Routes.channel_path(key))

      connect = open(conn, Routes.channel_connect_path(key))

      assert unbuilt(page) == {label, ["Automation", "Bots", label], 0}

      assert unbuilt(connect) ==
               {"Connect " <> label, ["Automation", "Bots", label, "Connect " <> label], 0}
    end
  end

  # The title, the trail and how many things its own part has to press.
  defp unbuilt(view) do
    page = view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query("[data-role=unbuilt]")
    assert has_element?(view, "[data-role=unbuilt]", "Not built yet")

    {page |> LazyHTML.query("h1") |> LazyHTML.text() |> plain(),
     page
     |> LazyHTML.query("[data-testid=page-crumbs] > span")
     |> Enum.map(&(&1 |> LazyHTML.text() |> plain())),
     page
     |> LazyHTML.query("[data-testid=page-head] button, [data-testid$='-unbuilt'] :is(a, button)")
     |> Enum.count()}
  end

  # Without the marks a translation sets around a name, and the dot between two crumbs.
  defp plain(text), do: text |> String.replace(~r/[^\w ]/u, "") |> String.trim()

  test "an installed platform stands in the place of the planned one", ctx do
    :ok = plug_in(:platforms, Telegram.Hook)
    view = ctx |> as([@bots, @channels]) |> open(Routes.bots_path())

    refute has_element?(view, "[data-testid=channels-planned][data-platform=telegram]")
    assert has_element?(view, "[data-testid=channels-planned][data-platform=slack]")
    assert has_element?(view, "[data-testid=channels-platform][data-platform='probe.telegram']")
  end

  test "an address that names nothing says so, with the way back", ctx do
    conn = as(ctx, ["admin:dashboard:automation:*"])

    for {path, testid} <- [
          {Routes.bot_path(Ash.UUID.generate()), "bot-not-here"},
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

  test "Clear empties the search box the words were typed in", ctx do
    view = ctx |> as([@bots]) |> open(Routes.bots_path())
    search = "[data-testid=bots-search]"

    view
    |> form(search <> " form")
    |> render_change(%{"form" => %{"q" => "no bot is called this"}})

    render_async(view)
    assert has_element?(view, search <> " input[name='form[q]'][value='no bot is called this']")

    view |> element("[data-testid=bots-clear]") |> render_click()
    assert_patch(view, Routes.bots_path())
    refute has_element?(view, search <> " input[name='form[q]'][value^=no]")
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
