# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotRoomsPageTest do
  @moduledoc """
  The rooms of a chat on the pages of a team and of a bot (#58, #59), as an admin, a master and a reader: which
  rooms they live in, what people there may ask, a rule set for all of them at once and taken back, and the team
  paused on one platform. Two sites stand beside each other, and nothing of one is on a page of the other.
  """

  # The page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.BotDesk, only: [bot!: 2, now: 1, team!: 2]
  import MishkaAutomation.Test.Chat

  alias MishkaAutomation.Bots.Rooms
  alias MishkaAutomation.{Provision, Scope}
  alias MishkaAutomationWeb.Routes

  @bots "admin:dashboard:automation:bots"
  @channels "admin:dashboard:automation:channels"

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    ctx = Map.put(ctx, :admin, admin)
    chat = connect_chat!(ctx)
    say(chat, "Hello")
    say(chat, "@Shop helper hello", in: group())
    drain()
    team = team!(ctx, name: "Desk")
    rooms = for room <- rooms(chat), do: arrange!(room, %{team_id: team.id}, admin)

    %{
      admin: admin,
      conn: log_in(build_conn_for_host(), admin),
      chat: chat,
      team: team,
      rooms: rooms
    }
  end

  defp arrange!(room, params, by) do
    {:ok, room} = Scope.update(now(room), :arrange, params, by)
    room
  end

  defp as(ctx, permissions) do
    permissions
    |> create_user_with_permissions!(site_id: ctx.site.id)
    |> then(&log_in(build_conn_for_host(), &1))
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp settled(view) do
    _first = render_async(view)
    _then = render_async(view)
    view
  end

  defp tab(conn, team), do: open(conn, Routes.team_path(team.id, "rooms"))

  defp text(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> Enum.map_join(
      " ",
      &(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" "))
    )
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp set(view, rule, value) do
    view |> form("[data-testid=team-rooms-rule-#{rule}]", %{rule => value}) |> render_change()
    settled(view)
  end

  defp rules(ctx, rule), do: ctx.rooms |> Enum.map(&Map.fetch!(now(&1), rule)) |> Enum.uniq()

  describe "the rooms of a team" do
    test "are there with what people and bots may do, and a link to their channel", ctx do
      view = tab(ctx.conn, ctx.team)

      assert length(ctx.rooms) == 2

      for room <- ctx.rooms,
          do: assert(has_element?(view, "[data-testid=team-room][data-room='#{room.id}']"))

      assert text(view, "team-rooms-fixed") =~ "Change something for a guest Never"
      assert text(view, "team-rooms-linked") =~ "0 people linked their account there."

      assert view |> element("[data-testid=team-rooms-channel]") |> render() =~
               Routes.channel_path("practice")

      assert view |> element("[data-testid=team-rooms-platform-practice]") |> render() =~ "2"
    end

    test "take a rule all at once, which Undo gives back to each as it was", ctx do
      [first, second] = ctx.rooms
      arrange!(first, %{reply: "never"}, ctx.admin)

      view = tab(ctx.conn, ctx.team)

      assert view |> element("[data-testid=team-rooms-rule-reply]") |> render() =~
               "Differs by room"

      set(view, "reply", "ask")
      assert rules(ctx, :reply) == ["ask"]

      send(
        view.pid,
        {:toast_undo, {:team_rooms, :reply, [{first.id, "never"}, {second.id, nil}]}}
      )

      settled(view)
      assert [now(first).reply, now(second).reply] == ["never", nil]
    end

    test "are never looser than their account, whatever the browser sends", ctx do
      {:ok, _account} = Scope.update(now(ctx.chat.account), :rule, %{work: "admin"}, ctx.admin)
      view = tab(ctx.conn, ctx.team)

      refute view |> element("[data-testid=team-rooms-rule-work]") |> render() =~
               ~s(value="everyone")

      before = rules(ctx, :work)
      render_change(view, "room_rule", %{"work" => "everyone"})
      settled(view)
      assert rules(ctx, :work) == before
    end

    test "rest together on their platform after a question, and wake again", ctx do
      view = tab(ctx.conn, ctx.team)
      press(view, "team-rooms-pause")
      assert render(view) =~ "answered when it is on again"
      assert Enum.all?(ctx.rooms, &is_nil(now(&1).paused_at))

      render_click(view, "question_confirm", %{})
      settled(view)
      assert Enum.all?(ctx.rooms, &now(&1).paused_at)
      assert text(view, "team-rooms-paused") =~ "Desk is paused on"
      refute has_element?(view, "[data-testid=team-rooms-pause]")

      press(view, "team-rooms-resume")
      settled(view)
      assert Enum.all?(ctx.rooms, &is_nil(now(&1).paused_at))
    end

    test "are gone from the tab as soon as another person takes them out", ctx do
      view = tab(ctx.conn, ctx.team)
      for room <- ctx.rooms, do: arrange!(room, %{team_id: nil}, ctx.admin)
      _heard = render(view)
      settled(view)
      assert text(view, "team-rooms-none") =~ "Desk lives in no room on"
    end
  end

  describe "who sees them" do
    test "somebody who may read the chats reads the rules as words", ctx do
      view = ctx |> as([@bots, @channels]) |> tab(ctx.team)
      assert has_element?(view, "[data-testid=team-room]")
      refute has_element?(view, "[data-testid=team-rooms-rule-reply]")
      refute has_element?(view, "[data-testid=team-rooms-pause]")

      for {event, params} <- [
            {"room_rule", %{"reply" => "never"}},
            {"ask_rest", %{}},
            {"do_rest", %{}}
          ] do
        render_click(view, event, params)
      end

      assert rules(ctx, :reply) == [nil]
      assert rules(ctx, :paused_at) == [nil]
    end

    test "somebody who may not read the chats sees no room, on no page", ctx do
      conn = as(ctx, [@bots])
      assert conn |> tab(ctx.team) |> has_element?("[data-testid=team-rooms-hidden]")

      refute conn
             |> open(Routes.team_path(ctx.team.id))
             |> has_element?("[data-testid=bot-rooms]")
    end

    test "a master sets them on All sites, and a team of another site has none of them", ctx do
      other = create_site!()
      boss = create_user_with_permissions!(["*"], site_id: other.id)
      Provision.install(other.id, boss)
      there = team!(%{ctx | site: other, admin: boss}, name: "Elsewhere")
      person = create_user_with_permissions!(["*"])
      master = log_in(build_conn_for_host(), person)

      assert Rooms.of(there, person) == []
      assert master |> tab(there) |> has_element?("[data-testid=team-rooms-none]")

      view = tab(master, ctx.team)
      set(view, "work", "admin")
      assert rules(ctx, :work) == ["admin"]
    end
  end

  describe "the page of a bot" do
    test "names the rooms of its team, and says that the lead answers there", ctx do
      member = bot!(ctx, %{name: "Helper", team_id: ctx.team.id})
      lead = open(ctx.conn, Routes.bot_path(ctx.team.lead_id))
      assert has_element?(lead, "[data-testid=bot-chat]")

      view = open(ctx.conn, Routes.bot_path(member.id))
      refute has_element?(view, "[data-testid=bot-chat]")

      uses = open(ctx.conn, Routes.bot_path(member.id, "uses"))
      assert has_element?(uses, "[data-testid=bot-rooms]")
      assert text(uses, "bot-talks") =~ "Only in the rooms of its team"
    end

    test "says that a bot on its own without a room is in no chat, and names its room", ctx do
      alone = bot!(ctx, %{name: "Alone"})
      view = open(ctx.conn, Routes.bot_path(alone.id, "uses"))
      assert text(view, "bot-talks") =~ "In no chat"
      refute has_element?(view, "[data-testid=bot-rooms]")

      arrange!(hd(ctx.rooms), %{team_id: nil, bot_id: alone.id}, ctx.admin)
      view = open(ctx.conn, Routes.bot_path(alone.id, "uses"))
      assert text(view, "bot-talks") =~ "It speaks only in its rooms"
      assert has_element?(view, "[data-testid=bot-rooms]")
    end
  end

  test "the tile of the bots says how many archived ones it leaves out", ctx do
    alone = bot!(ctx, %{name: "Alone"})
    before = ctx.conn |> open(Routes.bots_path()) |> text("bots-tiles")
    refute before =~ "archived"

    {:ok, _bot} = Scope.update(now(alone), :archive, %{archive_note: "No more."}, ctx.admin)
    assert ctx.conn |> open(Routes.bots_path()) |> text("bots-tiles") =~ "1 archived"
  end

  test "an account that is taken out takes its rooms from the tab", ctx do
    assert length(Rooms.of(ctx.team, ctx.admin)) == 2
    account = now(ctx.chat.account)
    {:ok, _account} = Scope.update(account, :disconnect, %{why: "No more."}, ctx.admin)
    assert Rooms.of(ctx.team, ctx.admin) == []
  end
end
