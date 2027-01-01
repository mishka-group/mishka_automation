# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.ConnectPageTest do
  @moduledoc """
  A chat account is connected on its page (#61), paused, ended and connected again on its
  platform's (#60), by a site admin and by a master on a picked site, against the practice chat.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.Chat
  import MishkaAutomation.Test.Memory, only: [queries_anywhere: 1]

  alias MishkaAutomation.{ChannelAccount, Settings}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Test.{BotDesk, Leaving}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @page Routes.channel_connect_path("practice")
  @channel Routes.channel_path("practice")
  @write "admin:dashboard:automation:channels:write"

  defp user(ctx, permissions \\ [@write]),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp admin(ctx, permissions \\ [@write]),
    do: log_in(build_conn_for_host(), user(ctx, permissions))

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()
  defp at(view), do: view |> element("[data-testid=connect-step][data-at=now]") |> render()

  defp paste(view, token),
    do: view |> form("#connect-keys-1-form", form: %{values: %{token: token}}) |> render_submit()

  defp accounts(ctx), do: Ash.read!(ChannelAccount, tenant: ctx.site.id, authorize?: false)

  test "an account is connected in its steps, and nothing that was typed is on the page or in the log",
       ctx do
    token = World.make_bot("Shop helper")
    %{id: me} = user = user(ctx)
    view = build_conn_for_host() |> log_in(user) |> open(@page)

    assert has_element?(view, "[data-testid=connect-platform-state]", "not started")
    assert at(view) =~ "Make a bot"
    refute has_element?(view, "#connect-help[phx-mounted]")
    press(view, "connect-next")

    log =
      capture_log(fn ->
        paste(view, "practice-1:nobody")
        assert at(view) =~ "does not know this bot token"
        assert [%{sealed_secrets: made, name: nil}] = accounts(ctx)
        assert byte_size(made) > 0

        paste(view, token)
        assert has_element?(view, "[data-testid=connect-found]", "It is Shop helper")
      end)

    refute log =~ token
    refute render(view) =~ token
    refute has_element?(view, "[data-testid=automation-channel-connect-page] input")

    press(view, "connect-next")
    assert has_element?(view, "[data-testid=connect-found]", "The address is set")
    press(view, "connect-next")
    assert has_element?(view, "[data-testid=connect-waiting]", "Waiting for your first message")

    [account] = accounts(ctx)
    chat = %{account: account, token: token}
    assert say(chat, "Hello") == 200
    drain()

    assert has_element?(view, "[data-testid=connect-found]", "Got your first message")
    press(view, "connect-next")
    assert has_element?(view, "[data-testid=connect-room]", "Lena Fischer")
    press(view, "connect-next")

    assert has_element?(view, "[data-testid=connect-finished]", "Shop helper")
    assert has_element?(view, "[data-testid=connect-platform-state]", "connected")
    assert [%{state: :connected, connected_by_id: ^me}] = accounts(ctx)
  end

  test "a page left half way goes on where it was, and starting over removes what was pasted",
       ctx do
    conn = admin(ctx)
    view = open(conn, @page)
    press(view, "connect-next")
    paste(view, World.make_bot("Shop helper"))

    again = open(conn, @page)
    assert has_element?(again, "[data-testid=connect-locked]")
    press(again, "connect-start-over")
    render_click(again, "question_confirm", %{})

    assert at(again) =~ "Make a bot"
    assert at(view) =~ "Make a bot"
    assert [%{step: 0, hints: hints, found: found}] = accounts(ctx)
    assert {hints, found} == {%{}, %{}}
  end

  test "a pasted token is not left without asking, and nothing is asked once its step is done",
       ctx do
    view = ctx |> admin() |> open(@page)
    press(view, "connect-next")
    token = World.make_bot("Shop helper")

    view |> form("#connect-keys-1-form", form: %{values: %{token: token}}) |> render_change()
    Leaving.leave(view, "/admin/dashboard/automation")
    assert Leaving.asks?(view)
    render_click(view, "question_cancel", %{})
    assert Leaving.armed?(view)

    paste(view, token)
    assert has_element?(view, "[data-testid=connect-found]", "It is Shop helper")
    refute Leaving.armed?(view)
  end

  test "Back to another address of the page asks, and a token still on the page keeps its guard",
       ctx do
    %{account: connected} = connect_chat!(ctx, by: user(ctx))
    first = @page <> "?account=" <> connected.id
    view = ctx |> admin() |> open(first)

    press(view, "connect-start-over")
    render_click(view, "question_confirm", %{})
    assert_patch(view, @page <> "?new=1")
    press(view, "connect-next")

    token = World.make_bot("Second helper")
    view |> form("#connect-keys-1-form", form: %{values: %{token: token}}) |> render_change()

    Leaving.leave(view, @page, step: true, patch: true)
    assert Leaving.asks?(view)
    render_click(view, "question_confirm", %{})
    assert_push_event(view, "pb:leave-step", %{})

    # The account that is being connected is the one both addresses open.
    render_patch(view, @page)
    assert has_element?(view, "#connect-keys-1-form")
    assert Leaving.armed?(view)

    Leaving.leave(view, first, step: true, patch: true)
    assert Leaving.asks?(view)
    render_click(view, "question_confirm", %{})
    assert_push_event(view, "pb:leave-step", %{})
    render_patch(view, first)
    refute has_element?(view, "#connect-keys-1-form")
    refute Leaving.armed?(view)
  end

  test "how much it hears is chosen on the page", ctx do
    view = ctx |> admin() |> open(@page)
    assert has_element?(view, "[data-testid=connect-way][data-way=meant][aria-checked=true]")
    view |> element("[data-testid=connect-way][data-way=every]") |> render_click()

    assert has_element?(view, "[data-testid=connect-way][data-way=every][aria-checked=true]")
    assert has_element?(view, "[data-testid=connect-heard]", "Read, then dropped")
    assert [%{way: "every"}] = accounts(ctx)
  end

  test "a master picks a site first, and then connects one there", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    conn = log_in(build_conn_for_host(), master)
    all = open(conn, @page)
    assert has_element?(all, "[data-testid=channel-pick-site]")
    refute has_element?(all, "[data-testid=connect-steps]")

    AdminSite.keep(master, ctx.site.id)
    view = open(conn, @page)
    press(view, "connect-next")
    paste(view, World.make_bot("Shop helper"))
    assert has_element?(view, "[data-testid=connect-found]", "It is Shop helper")
    assert [%{name: "Shop helper"}] = accounts(ctx)
  end

  test "a connected account is on its platform's page, on Bots and in Settings, and is held there",
       ctx do
    chat = connect_chat!(ctx, by: user(ctx))
    conn = admin(ctx, [@write, "admin:dashboard:automation:bots"])
    view = open(conn, @channel)
    row = "[data-testid=channel-account][data-state="

    assert has_element?(view, row <> "connected]", "Shop helper")

    assert has_element?(
             view,
             "[data-testid=channel-head-code]:not([disabled])",
             "Make a link code"
           )

    assert has_element?(view, "[data-testid=channel-head-disconnect]")
    press(view, "channel-head-pause")
    render_submit(view, "question_confirm", %{"reason" => "We are moving"})
    assert has_element?(view, row <> "paused]")
    refute has_element?(view, "[data-testid=channel-head-pause]")
    assert has_element?(view, "[data-testid=channel-paused]", "We are moving")
    assert has_element?(view, "#gervaz-toasts", "Undo")
    say(chat, "Are you there?")
    press(view, "channel-resume")
    assert has_element?(view, row <> "connected]")
    # The Undo of the pause would do nothing now, so its toast went.
    refute has_element?(view, "#gervaz-toasts", "Undo")

    assert [
             %{
               label: "Practice chat",
               summary: "Shop helper",
               account: :connected,
               page: @channel
             }
           ] =
             ctx.site.id |> Settings.Channels.all() |> Enum.filter(& &1.account)

    press(view, "channel-disconnect")
    assert render(view) =~ "This cannot be taken back."
    render_submit(view, "question_confirm", %{"reason" => ""})
    refute has_element?(view, row <> "disconnected]")
    render_submit(view, "question_confirm", %{"reason" => "Another bot"})
    assert has_element?(view, row <> "disconnected]", "Another bot")

    {:ok, connect, _html} =
      view |> element("[data-testid=channel-again]") |> render_click() |> follow_redirect(conn)

    assert at(connect) =~ "Make a bot"
  end

  test "the last step picks the team of a room, and a room of another account is not opened",
       ctx do
    chat = connect_chat!(ctx, by: user(ctx))
    [room] = rooms(chat)
    boss = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    team = BotDesk.team!(%{site: ctx.site, admin: boss}, name: "Support")
    view = ctx |> admin() |> open(@page)
    assert has_element?(view, "[data-testid=connect-room]", "No team yet")

    press(view, "connect-room-team")
    render_async(view)

    view
    |> form("#channel-room-form-1-form")
    |> render_submit(%{"form" => %{"team_id" => team.id}})

    render_async(view)
    assert has_element?(view, "[data-testid=connect-room]", "Support")
    assert [%{team_id: id}] = rooms(chat)
    assert id == team.id

    other = connect_chat!(ctx, by: user(ctx), name: "Another")
    [theirs] = rooms(other)
    render_click(view, "room", %{"id" => theirs.id})
    render_async(view)
    refute has_element?(view, "#channel-room-form-2-form")
    render_click(view, "room", %{"id" => room.id})
    render_async(view)
    assert has_element?(view, "#channel-room-form-2-form")
  end

  test "who may only look sees the accounts and no button", ctx do
    connect_chat!(ctx, by: user(ctx))
    conn = admin(ctx, ["admin:dashboard:automation:channels"])
    view = open(conn, @channel)
    assert has_element?(view, "[data-testid=channel-account]", "Shop helper")
    refute has_element?(view, "[data-testid=channel-account] button")
    assert {:error, {:redirect, _elsewhere}} = live(conn, @page)
  end

  test "the page reads the site's accounts once, however many platforms are here", ctx do
    connect_chat!(ctx, by: user(ctx))
    conn = admin(ctx)

    {_view, tables} =
      queries_anywhere(fn ->
        view = open(conn, @channel)
        render_async(view)
        view
      end)

    # The first paint, the connected one, and one for the numbers; the rows of the rooms name it.
    assert Enum.count(tables, &(&1 == "mishka_automation_channel_accounts")) == 3
  end
end
