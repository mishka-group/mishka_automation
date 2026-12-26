# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsChannelsTest do
  @moduledoc """
  The Chat channels part of the Settings page and everything that counts chat platforms: they
  are the platforms installed plugins add on `"automation:channels"`
  (`MishkaAutomation.Settings.Channels`), so with none the part says no plugin is installed and
  names no platform, and a plugin's platform is listed, opens its plugin's page, says Connected
  once the site has its account, and makes that connection a chat channel in the table.
  """
  # serve_localhost!/1 caches the master site for the whole node; plug_in rebuilds a global event.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.Channels
  alias MishkaAutomation.Test.Hooks.Channels, as: TestChannels

  defmodule Malformed do
    @moduledoc false
    def call(%{channels: channels} = data),
      do:
        {:reply,
         %{
           data
           | channels:
               channels ++
                 [
                   %{label: "No key"},
                   %{key: "test_chat.room", label: "Again", connection_kind: "bearer"}
                 ]
         }}
  end

  @path "/admin/dashboard/automation/settings?section=channels"
  @platforms ["Telegram", "Slack", "Discord", "WhatsApp", "GitHub issues", "X direct messages"]

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    conn = log_in(build_conn_for_host(), admin)
    %{admin: admin, site_conn: conn, opts: [actor: admin, tenant: site.id]}
  end

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  test "with no channel plugin the part says so and names no platform", ctx do
    assert Channels.all() == []

    for conn <- [ctx.conn, ctx.site_conn] do
      view = open(conn)
      html = unmarked(render(view))

      assert has_element?(
               view,
               "[data-testid=settings-channels-empty]",
               "No plugin brings a chat"
             )

      refute has_element?(view, "[data-testid=settings-channels-empty]", "automation:channels")
      refute has_element?(view, "[data-testid=settings-channel]")
      refute has_element?(view, "[data-testid=settings-menu-channels-count]")
      for name <- @platforms, do: refute(html =~ name)
    end
  end

  test "the drawer of a missing platform says how one is added, and names none", ctx do
    view = open(ctx.site_conn)
    view |> element("[data-testid=settings-channels-connect]") |> render_click()
    drawer = view |> element("[data-testid=settings-channel-missing-drawer]") |> render()

    assert unmarked(drawer) =~ "A platform comes with its plugin."

    assert unmarked(drawer) =~
             "For developers: a platform is one plugin on the event automation:channels."

    refute unmarked(drawer) =~ "What exists today"
    for name <- @platforms, do: refute(unmarked(drawer) =~ name)
  end

  test "a plugin's platforms are listed, open its plugin's page and are connected by their account",
       ctx do
    :ok = plug_in(Channels.event(), TestChannels, %{extension: :test_chat})

    assert [
             %{key: "test_chat.room", plugin: "test_chat", service: :chat},
             %{key: "test_chat.issues", plugin: "test_chat", service: :oauth_app}
           ] = Channels.all()

    view = open(ctx.site_conn)
    refute has_element?(view, "[data-testid=settings-channels-empty]")
    assert has_element?(view, "[data-testid=settings-menu-channels-count]", "2")

    assert has_element?(
             view,
             ~s{[data-testid=settings-channel][href="/admin/dashboard/automation/settings/plugins/test_chat"]},
             "Test chat"
           )

    refute has_element?(view, "[data-testid=settings-channel-state]", "Connected")

    MishkaAutomation.create_connection!(
      %{
        name: "Test chat bot",
        kind: "bearer",
        secret: "chat-secret-for-the-test",
        base_url: "https://chat.example"
      },
      ctx.opts
    )

    view = open(ctx.site_conn)
    assert has_element?(view, "[data-testid=settings-channel-state]", "Connected")

    {:ok, table, _html} =
      live(ctx.site_conn, "/admin/dashboard/automation/settings?section=connections")

    render_async(table)
    assert has_element?(table, "[data-testid=connection-service]", "Chat channel")

    plugins = open(ctx.site_conn, "/admin/dashboard/automation/settings?section=plugins")
    assert has_element?(plugins, "[data-testid=settings-plugin-test_chat-switch]")
  end

  test "a platform's account connected elsewhere says Connected without a reload", ctx do
    :ok = plug_in(Channels.event(), TestChannels, %{extension: :test_chat})
    view = open(ctx.site_conn)
    refute has_element?(view, "[data-testid=settings-channel-state]", "Connected")

    MishkaAutomation.create_connection!(
      %{
        name: "Test chat bot",
        kind: "bearer",
        secret: "chat-secret-for-the-test",
        base_url: "https://chat.example"
      },
      ctx.opts
    )

    render(view)
    render(view)
    render(view)
    assert has_element?(view, "[data-testid=settings-channel-state]", "Connected")
  end

  test "the Plugins part lists Automation's own and the installed plugins, never one to come",
       ctx do
    :ok = plug_in("automation:run:before_start", Malformed, %{extension: :req})
    view = open(ctx.site_conn, "/admin/dashboard/automation/settings?section=plugins")

    names =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=settings-plugin-name]")

    titles = Enum.map(names, &(&1 |> LazyHTML.text() |> String.trim()))

    assert "The engine" in titles
    assert "Autonomy levels" in titles

    for id <- ~w(telegram slack discord),
        do:
          assert(
            has_element?(view, "[data-testid=settings-plugin-mishka_automation_#{id}-switch]")
          )

    assert "Req" in titles

    # A package's short name is its title; what it says of itself stands below.
    about = "[data-testid=settings-plugin-about]"
    assert has_element?(view, about, to_string(Application.spec(:req, :description)))
    refute has_element?(view, "[data-testid=settings-plugins] [data-testid=sample-chip]")

    for id <- ~w(mishka_automation_ai mishka_automation_channels mishka_automation_teams),
        do: refute(has_element?(view, "[data-testid=settings-plugin-#{id}-switch]"))

    assert MishkaAutomation.Settings.Installed.fetch("mishka_automation_teams", ctx.site.id) ==
             nil
  end

  test "a platform with no key or no label is dropped with one log line, the first of a key kept" do
    :ok = plug_in(Channels.event(), TestChannels, %{extension: :test_chat, priority: 10})
    :ok = plug_in(Channels.event(), Malformed, %{extension: :test_chat_broken, priority: 20})

    log = capture_log(fn -> send(self(), {:all, Channels.all()}) end)

    assert_received {:all, channels}

    assert Enum.map(channels, &{&1.key, &1.label}) ==
             [{"test_chat.room", "Test chat"}, {"test_chat.issues", "Test issues"}]

    assert log =~ "dropped a malformed chat platform"
  end
end
