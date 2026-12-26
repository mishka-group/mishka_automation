# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotBoardsPageTest do
  @moduledoc """
  What the pages of the bots say at a glance (#38, #58, #59): the card of a team, where a team and a bot belong, who
  spends the budget, and what a settings tab does with changes that are not saved. As an admin of the site and a master,
  with another site beside it.
  """

  # The page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.BotDesk, only: [bot!: 2, now: 1, say!: 3, team!: 2]

  import MishkaAutomation.Test.Chat, only: [connect_chat!: 1]
  import MishkaAutomation.Test.Spend, only: [usage!: 2]

  alias MishkaAutomation.{Bot, BotHold, Provision}
  alias MishkaAutomationWeb.Routes

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    ctx = Map.put(ctx, :admin, admin)
    team = team!(ctx, name: "Desk")

    %{
      admin: admin,
      conn: log_in(build_conn_for_host(), admin),
      master: log_in(build_conn_for_host(), create_user_with_permissions!(["*"])),
      team: team,
      lead: Ash.get!(Bot, team.lead_id, tenant: ctx.site.id, authorize?: false),
      member: bot!(ctx, %{name: "Fact checker", team_id: team.id})
    }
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

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map_join(
      " ",
      &(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" "))
    )
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  # What wakes of `bot` cost this month.
  defp cost!(ctx, bot, cost) do
    bot
    |> say!(ctx.admin, %{wake: false})
    |> Ash.Seed.update!(%{
      cost: Decimal.new(cost),
      taken_at: DateTime.utc_now(),
      state: :answered,
      ended_at: DateTime.utc_now()
    })
  end

  test "the list draws each team with its project, its bots and its day, before the bots", ctx do
    site = create_site!()
    far = create_user_with_permissions!(["*"], site_id: site.id)
    Provision.install(site.id, far)
    theirs = team!(%{site: site, admin: far}, name: "Far desk")

    view = open(ctx.conn, Routes.bots_path())
    card = "[data-testid=team-card][data-team='#{ctx.team.id}']"
    assert text(view, card <> " [data-role=project]") == "The site's first project"

    assert text(view, card <> " [data-role=day]") ==
             "0 in the mailbox 0 wakes today 0 asked a person"

    assert has_element?(
             view,
             card <> " [data-role=tile][data-state=asleep][title*='Fact checker']"
           )

    refute has_element?(view, "[data-team='#{theirs.id}']")

    page = render(view)
    [teams, table] = for id <- ["bot-teams-table", "bots-table"], do: :binary.match(page, id)
    assert teams < table

    master = open(ctx.master, Routes.bots_path())
    assert has_element?(master, card)
    assert has_element?(master, "[data-team='#{theirs.id}'] [data-role=tile]")
  end

  test "a team its spent budget holds is among the held ones, with the way to raise it", ctx do
    usage!(ctx.site, team_id: team!(ctx, name: "Release crew", cap: 13).id, cost: "13.00")

    # A master on every site reads teams of many, so the row says whose it is.
    for {conn, whose} <- [{ctx.conn, ""}, {ctx.master, " #{ctx.site.name}"}] do
      view = open(conn, Routes.bots_path())

      assert text(view, "[data-testid=team-spent]") =~
               "Release crew#{whose} Budget reached $13.00 of $13.00"

      assert has_element?(view, "a[data-testid=team-spent-raise]", "Raise the budget")
      assert text(view, "[data-testid=bots-tile-teams]") =~ "1 on hold"
    end
  end

  test "the list says how many bots each state has, and whether a chat is connected", ctx do
    connect_chat!(ctx)
    view = open(ctx.conn, Routes.bots_path())
    assert text(view, "[data-testid=bots-state-all]") == "All 2"
    assert text(view, "[data-testid=bots-state-asleep]") == "Asleep 2"
    assert text(view, "[data-testid=channels-platform][data-platform=practice]") =~ "Connected"

    # An account is one site's, so nobody on All sites is told that a platform is not connected.
    all = open(ctx.master, Routes.bots_path())
    refute text(all, "[data-testid=channels-platform]") =~ "onnected"
  end

  test "a bot says what it is in its team, and leads back to it", ctx do
    alone = bot!(ctx, %{name: "Clerk"})

    for {bot, role} <- [
          {ctx.lead, "Lead of Desk"},
          {ctx.member, "Member of Desk"},
          {alone, "Works alone"}
        ],
        conn <- [ctx.conn, ctx.master] do
      view = open(conn, Routes.bot_path(bot.id))
      assert text(view, "[data-testid=bot-role]") == role

      assert has_element?(view, "nav a[href='#{Routes.team_path(ctx.team.id)}']") ==
               (bot.id != alone.id)
    end
  end

  test "what a bot holds opens in the mailbox of its team, in the folder where it lies", ctx do
    item = say!(ctx.lead, ctx.admin, %{wake: false})
    view = open(ctx.conn, Routes.bot_path(ctx.lead.id))
    [path] = view |> render() |> LazyHTML.from_fragment() |> hold_path()
    mail = open(ctx.conn, path)
    assert has_element?(mail, "[data-testid=team-item] [data-item='#{item.id}']")
    assert has_element?(mail, "[data-testid=team-folder-inbox][aria-current=page]")
  end

  defp hold_path(page),
    do: page |> LazyHTML.query("[data-testid=bot-hold]") |> LazyHTML.attribute("href")

  test "the team says who spends its budget, and a bot its part of it", ctx do
    cost!(ctx, ctx.lead, "0.30")
    cost!(ctx, ctx.member, "0.10")

    view = open(ctx.conn, Routes.team_path(ctx.team.id, "budget"))
    row = &"[data-testid=team-split-row][data-bot='#{&1.id}']"
    assert text(view, row.(ctx.lead)) =~ "75%"
    assert text(view, row.(ctx.member)) =~ "25%"
    assert text(view, row.(ctx.member)) =~ "The site's default model"
    assert has_element?(view, "[data-testid=team-split]")
  end

  test "a hold is taken back with the Undo of its toast", ctx do
    view = open(ctx.conn, Routes.team_path(ctx.team.id))
    render_click(view, "do_hold", %{"reason" => "Old prices"})
    settled(view)
    assert has_element?(view, "[data-testid=team-held]")

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    settled(view)
    refute has_element?(view, "[data-testid=team-held]")

    assert [%{lifted_at: %DateTime{}}] =
             Ash.read!(BotHold, tenant: ctx.site.id, authorize?: false, page: false)
  end

  test "changes that are not saved are said, hold the tabs, and go with Discard", ctx do
    for {path, tab, form} <- [
          {Routes.team_path(ctx.team.id, "settings"), "team-settings", "Desk"},
          {Routes.bot_path(ctx.member.id, "settings"), "bot-settings", "Fact checker"}
        ],
        conn <- [ctx.conn, ctx.master] do
      view = open(conn, path)
      refute has_element?(view, "[data-testid=#{tab}-dirty]")

      view
      |> form("[data-testid=#{tab}] form", %{"form" => %{"name" => "Another"}})
      |> render_change()

      settled(view)
      assert has_element?(view, "[data-testid=#{tab}-dirty]", "Changes not saved")
      assert has_element?(view, "#automation-leave-guard[data-armed=true]")

      press(view, "#{tab}-discard")
      settled(view)
      refute has_element?(view, "[data-testid=#{tab}-dirty]")
      assert has_element?(view, "[data-testid=#{tab}] input[value='#{form}']")
    end
  end

  test "a new team leads to its rooms, and tells where its answers go", ctx do
    view = open(ctx.conn, Routes.team_path(ctx.team.id))
    assert has_element?(view, "[data-testid=team-new-rooms][href*='tab=rooms']")
    assert text(view, "[data-testid=team-results]") =~ "in the chat that asked"
    assert text(view, "[data-testid=team-short-rooms]") == "no room yet"
    assert now(ctx.team).archived_at == nil
  end
end
