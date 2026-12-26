# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotTeamsPagesTest do
  @moduledoc """
  The teams of bots on their pages (#58, #38), as an admin of the site, a master and a reader: a team is made
  in its window, held with why and let go; its mailbox opens an item and does with it what a person may;
  its budget, its wakes and its settings; it ends in its window; and the Overview and the live map show it.
  """

  # The page's host and the stand-in provider are the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.BotDesk, only: [bot!: 2, now: 1, say!: 2, say!: 3, team!: 2]

  alias MishkaAutomation.{Bot, BotItem, BotTalk, BotTeam, Provision, Scope}
  alias MishkaAutomation.Bots.{Mail, Rules, Wakes}
  alias MishkaAutomationWeb.Bots.Duty
  alias MishkaAutomationWeb.Routes

  @bots "admin:dashboard:automation:bots"
  @knowledge "admin:dashboard:automation:knowledge"

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    %{admin: admin, conn: log_in(build_conn_for_host(), admin)}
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

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp text(view, testid), do: view |> texts("[data-testid=#{testid}]") |> Enum.join(" ")
  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp save(view, window, params) do
    view |> form("##{window} form", %{"form" => params}) |> render_submit()
    settled(view)
  end

  # Picks `record` in the searchable field `field` of the window's form, and saves it.
  defp pick(view, window, field, record) do
    view
    |> element("##{window} [id^=search-select-][id$=-#{field}]")
    |> render_hook("relation_select", %{
      "filter" => field,
      "id" => record.id,
      "label" => record.name
    })

    view |> element("##{window} form") |> render_submit()
    settled(view)
  end

  defp lead(team), do: Ash.get!(Bot, team.lead_id, tenant: team.site_id, authorize?: false)

  # What the lead's wake leaves when it hands a part to `bot`.
  defp part!(item, bot) do
    engine = [tenant: item.site_id, authorize?: false]
    handed = Mail.line(:hand_on, nil, bot.name) |> Map.put("who", "Lead")
    Ash.Seed.update!(item, %{state: :parts, trail: [handed]})

    BotItem
    |> Ash.Changeset.for_create(
      :hand_on,
      %{
        parent_id: item.id,
        bot_id: bot.id,
        team_id: bot.team_id,
        text: "Check the refund days.",
        through: [item.bot_id]
      },
      engine
    )
    |> Ash.create!()
  end

  defp item_path(team, item, folder \\ "inbox"),
    do: Routes.team_path(team.id, "mail") <> "&folder=#{folder}&item=#{item.id}"

  describe "Bots" do
    test "makes a team in its window, all of it at once, and shows its card", ctx do
      view = open(ctx.conn, Routes.bots_path())
      press(view, "bots-new-team")

      save(view, "team-window", %{
        "name" => "Desk",
        "job" => "Answers questions about refunds.",
        "lead_name" => "Lead"
      })

      settled(view)
      assert [%BotTeam{name: "Desk", owner_id: owner} = team] = Ash.read!(BotTeam, opts(ctx))
      assert owner == ctx.admin.id
      assert %{name: "Lead"} = lead(team)
      assert has_element?(view, "[data-testid=team-card][data-team='#{team.id}'][data-state=new]")
      card = text(view, "team-card")
      assert card =~ "Desk"
      assert card =~ "led by Lead"
      assert card =~ "$20"
      assert text(view, "bots-tile-teams") =~ "1"
    end

    test "makes a team like a support desk, with its lead, its members and its rules", ctx do
      view = open(ctx.conn, Routes.bots_path())
      press(view, "bots-new-team")
      view |> element("[data-testid=start-from-card][data-key=support]") |> render_click()
      settled(view)
      save(view, "team-window", %{"depth" => "1", "quiet" => "night"})

      assert [%BotTeam{name: "Support desk"} = team] = Ash.read!(BotTeam, opts(ctx))
      assert %{depth: 1, quiet: :night, stuck: :ask} = team
      assert %{name: "Triage bot", words: "I read a message" <> _rest} = lead(team)

      bots = Ash.read!(Bot, opts(ctx))

      assert ["Answer bot", "Refund helper", "Triage bot"] ==
               bots |> Enum.map(& &1.name) |> Enum.sort()

      assert Enum.all?(bots, &(&1.team_id == team.id and &1.owner_id == ctx.admin.id))
      assert length(Rules.all(team)) == 2

      page = open(ctx.conn, Routes.team_path(team.id))
      kept = texts(page, "[data-testid=team-rule-kept]")
      assert Enum.any?(kept, &(&1 =~ "at most 1 deep"))
    end

    test "a held team stands above the others, and its hold is lifted there", ctx do
      team = team!(ctx, name: "Desk")

      Scope.create(
        MishkaAutomation.BotHold,
        :hold,
        %{team_id: team.id, note: "Old prices"},
        ctx.admin,
        ctx.site.id
      )

      view = open(ctx.conn, Routes.bots_path())
      assert text(view, "bots-held") =~ "Old prices"
      assert has_element?(view, "[data-testid=team-card][data-state=held]")

      press(view, "team-hold-lift")
      render_click(view, "question_confirm", %{})
      settled(view)
      refute has_element?(view, "[data-testid=bots-held]")
      refute has_element?(view, "[data-testid=team-card][data-state=held]")
    end
  end

  describe "the page of a team" do
    test "opens each of its tabs, for its admin and for a master on All sites", ctx do
      team = team!(ctx, name: "Desk")
      team |> lead() |> say!(ctx.admin, %{wake: false})
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))

      for conn <- [ctx.conn, master],
          {tab, testid} <- [
            {"overview", "team-overview"},
            {"mail", "team-mail"},
            {"budget", "team-budget"},
            {"rooms", "team-rooms"},
            {"activity", "team-activity"},
            {"settings", "team-settings"}
          ] do
        view = open(conn, Routes.team_path(team.id, tab))
        assert has_element?(view, "[data-testid=#{testid}]"), tab
      end

      assert master |> open(Routes.team_path(team.id)) |> has_element?("[data-testid=team-site]")
    end

    test "is held with why and let go, in the person's name", ctx do
      team = team!(ctx, name: "Desk")
      view = open(ctx.conn, Routes.team_path(team.id))

      press(view, "team-head-hold")
      render_click(view, "do_hold", %{"reason" => "Old prices"})
      settled(view)
      assert text(view, "team-held") =~ "Held by you"
      assert text(view, "team-held") =~ "Old prices"
      refute has_element?(view, "[data-testid=team-head-hold]")

      press(view, "team-head-lift")
      render_click(view, "question_confirm", %{})
      settled(view)
      refute has_element?(view, "[data-testid=team-held]")

      budget = open(ctx.conn, Routes.team_path(team.id, "budget"))
      assert text(budget, "team-changes") =~ "held the team : Old prices"
    end

    test "takes a bot in, changes in its settings, and ends in its window", ctx do
      team = team!(ctx, name: "Desk")

      alone =
        MishkaAutomation.make_bot!(%{name: "Alone", job: "Looks things up."}, opts(ctx))

      view = open(ctx.conn, Routes.team_path(team.id))
      press(view, "team-add")
      pick(view, "team-add-window", "record_id", alone)
      assert %{team_id: team_id} = now(alone)
      assert team_id == team.id
      assert has_element?(view, "[data-testid=team-member][data-bot='#{alone.id}']")

      settings = open(ctx.conn, Routes.team_path(team.id, "settings"))

      settings
      |> form("[data-testid=team-settings] form", %{
        "form" => %{"name" => "Help", "stuck" => "lead", "quiet" => "weekend", "depth" => "3"}
      })
      |> render_submit()

      settled(settings)
      assert %{name: "Help", stuck: :lead, quiet: :weekend, depth: 3} = now(team)

      press(settings, "team-archive")
      save(settings, "team-end-window", %{"archive_note" => "One desk now"})
      assert %{archived_at: %DateTime{}} = now(team)
      assert text(settings, "team-archived") =~ "One desk now"
      assert %{team_id: nil, archived_at: nil} = now(alone)
    end

    test "is not there for another site, and a reader finds no button on it", ctx do
      team = team!(ctx, name: "Desk")
      item = team |> lead() |> say!(ctx.admin, %{wake: false})
      other = create_site!()
      far = create_user_with_permissions!(["*"], site_id: other.id)
      page = build_conn_for_host(other.host) |> log_in(far) |> open(Routes.team_path(team.id))
      assert has_element?(page, "[data-testid=team-not-here]")

      reader = as(ctx, [@bots, @knowledge])
      page = open(reader, Routes.team_path(team.id))

      for part <- ~w(team-head-hold team-head-edit team-head-talk team-add),
          do: refute(has_element?(page, "[data-testid=#{part}]"), part)

      render_click(page, "do_hold", %{"reason" => "Mine"})
      refute has_element?(page, "[data-testid=team-held]")

      mail = open(reader, item_path(team, item))
      assert text(mail, "team-thread") =~ "How long does a refund take?"
      refute has_element?(mail, "[data-testid=item-answer]")
      render_click(mail, "item_away", %{"id" => item.id})
      refute has_element?(mail, "#item-window")
      assert %{state: :waiting} = now(item)
    end
  end

  describe "a bot of a team" do
    test "that leads it stays, and its page says so until another leads", ctx do
      team = team!(ctx, name: "Desk")
      lead = lead(team)
      other = bot!(ctx, %{name: "Second", team_id: team.id})
      view = open(ctx.conn, Routes.bot_path(lead.id, "settings"))

      assert text(view, "bot-settings") =~ "It leads Desk. Choose another lead first."
      assert has_element?(view, "[data-testid=bot-archive][disabled]")
      assert has_element?(view, "[data-testid=bot-leads][href*='#{team.id}']")

      press(view, "bot-head-move")
      assert unmarked(render(view)) =~ "#{lead.name} leads Desk. Choose another lead"
      refute has_element?(view, "#bot-move-window")

      {:ok, _team} = Scope.update(team, :edit, %{lead_id: other.id}, ctx.admin)
      view = open(ctx.conn, Routes.bot_path(lead.id, "settings"))
      refute has_element?(view, "[data-testid=bot-leads]")
      refute has_element?(view, "[data-testid=bot-archive][disabled]")
    end

    test "goes to another one with what waits for it, by an admin and by a master", ctx do
      home = team!(ctx, name: "Desk")
      there = team!(ctx, name: "Newsroom")
      bot = bot!(ctx, %{name: "Writer", team_id: home.id})
      item = say!(bot, ctx.admin, %{wake: false})
      master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))

      for {%{id: team_id} = team, conn} <- [{there, ctx.conn}, {home, master}] do
        view = open(conn, Routes.bot_path(bot.id))
        press(view, "bot-head-move")
        pick(view, "bot-move-window", "team_id", team)

        refute has_element?(view, "#bot-move-window")
        assert %{team_id: ^team_id} = now(bot)
        assert %{team_id: ^team_id, state: :waiting} = now(item)
      end
    end
  end

  describe "the mailbox" do
    test "sorts its items in folders, finds one and opens it", ctx do
      team = team!(ctx, name: "Desk")
      lead = lead(team)
      one = say!(lead, ctx.admin, %{wake: false, text: "Where is order 12?"})
      say!(lead, ctx.admin, %{wake: false, text: "Write the note.", kind: :work})
      say!(lead, ctx.admin, %{text: "Say please.", kind: :rule})

      view = open(ctx.conn, Routes.team_path(team.id, "mail") <> "&folder=done&kind=rule")
      assert [row] = texts(view, "[data-testid=team-mail-row]")
      assert row =~ "Say please."

      view = open(ctx.conn, Routes.team_path(team.id, "mail") <> "&folder=done&kind=work")
      assert [] = texts(view, "[data-testid=team-mail-row]")

      view = open(ctx.conn, Routes.team_path(team.id, "mail"))
      assert text(view, "team-folder-inbox") =~ "2"
      assert length(texts(view, "[data-testid=team-mail-row]")) == 2
      assert has_element?(view, "[data-testid=team-item-empty]")

      view = open(ctx.conn, Routes.team_path(team.id, "mail") <> "&kind=work")
      assert [row] = texts(view, "[data-testid=team-mail-row]")
      assert row =~ "Write the note."

      view = open(ctx.conn, Routes.team_path(team.id, "mail") <> "&q=order")
      assert [row] = texts(view, "[data-testid=team-mail-row]")
      assert row =~ "Where is order 12?"

      view = open(ctx.conn, item_path(team, one))
      assert text(view, "team-thread") =~ "Where is order 12?"
    end

    test "shows a part beside the item it is of, each a press away", ctx do
      team = team!(ctx, name: "Desk")

      checker =
        MishkaAutomation.make_bot!(
          %{name: "Checker", job: "Checks a text.", team_id: team.id},
          opts(ctx)
        )

      item = team |> lead() |> say!(ctx.admin, %{wake: false})
      part = part!(item, checker)

      view = open(ctx.conn, item_path(team, item))
      assert text(view, "team-item-part") =~ "Checker"
      assert text(view, "team-item") =~ "Waits for its parts"
      refute has_element?(view, "[data-testid=team-item-depth]")

      view |> element("[data-testid=team-item-part]") |> render_click()
      settled(view)
      assert text(view, "team-item-depth") =~ "depth 1 of 2"
      assert text(view, "team-item-whole") =~ "How long does a refund take?"

      view = open(ctx.conn, Routes.team_path(team.id, "mail") <> "&kind=handoff")
      assert [row] = texts(view, "[data-testid=team-mail-row]")
      assert row =~ part.text
    end

    test "a person answers in the bot's place, and gives the talk back", ctx do
      team = team!(ctx, name: "Desk")
      item = team |> lead() |> say!(ctx.admin, %{wake: false})
      view = open(ctx.conn, item_path(team, item))

      press(view, "item-answer")
      told = %{"answer" => "Fourteen days, says Kim.", "rule" => "A refund takes 14 days."}
      save(view, "item-window", told)
      assert [%{text: "A refund takes 14 days."}] = Rules.all(team)
      assert %{state: :answered, answer: "Fourteen days, says Kim."} = now(item)
      assert text(view, "team-thread") =~ "Fourteen days, says Kim."
      assert [%BotTalk{}] = Ash.read!(BotTalk, opts(ctx))

      waits = team |> lead() |> say!(ctx.admin, %{text: "And in summer?"})
      view = open(ctx.conn, item_path(team, waits, "person"))
      assert text(view, "team-folder-person") =~ "1"
      press(view, "item-back")
      settled(view)
      assert %{state: :waiting} = now(waits)
      assert [] = Ash.read!(BotTalk, opts(ctx))
    end

    test "a person gives it to another bot, puts it away, closes it and opens it again", ctx do
      team = team!(ctx, name: "Desk")
      item = team |> lead() |> say!(ctx.admin, %{wake: false})

      other =
        MishkaAutomation.make_bot!(
          %{name: "Second", job: "Looks things up.", team_id: team.id},
          opts(ctx)
        )

      view = open(ctx.conn, item_path(team, item))
      press(view, "item-give")
      pick(view, "item-window", "bot_id", other)
      assert %{bot_id: bot_id, state: :waiting, wake: true} = now(item)
      assert bot_id == other.id

      press(view, "item-later")
      save(view, "item-window", %{"at" => "change"})
      assert %{state: :waiting, put_off_by: :person} = now(item)

      press(view, "item-away")
      view |> form("#item-window form", %{"form" => %{"what" => "tell"}}) |> render_change()
      save(view, "item-window", %{"what" => "tell", "say" => "Not ours."})
      assert %{state: :closed} = now(item)
      assert text(view, "team-thread") =~ "Not ours."

      press(view, "item-reopen")
      settled(view)
      assert %{state: :waiting, wake: true} = now(item)
    end

    test "stops the wake that goes for an item a person takes", ctx do
      team = team!(ctx, name: "Desk")
      item = team |> lead() |> say!(ctx.admin)
      assert {:ok, %BotItem{state: :taken, run_id: run_id}} = Wakes.begin(item)
      view = open(ctx.conn, item_path(team, item, "working"))
      assert text(view, "team-folder-working") =~ "1"

      press(view, "item-answer")
      save(view, "item-window", %{"answer" => "Fourteen days."})

      assert Ash.get!(MishkaAutomation.Run, run_id, action: :read_any, authorize?: false).state ==
               :cancelled
    end
  end

  test "the Overview and the live map show the teams, held ones as held", ctx do
    team!(ctx, name: "Desk")
    view = open(ctx.conn, Routes.overview_path())
    assert text(view, "overview-bots") =~ "Desk"

    map = open(ctx.conn, Routes.control_path())
    assert map |> render() |> unmarked() =~ "Desk"
  end

  test "the bots on duty cost the same queries for one team as for three", ctx do
    team!(ctx, name: "One")
    {%{teams: [_one]}, few} = queries(fn -> Duty.read(ctx.admin) end)
    for name <- ["Two", "Three"], do: team!(ctx, name: name)
    {%{teams: [_, _, _]}, many} = queries(fn -> Duty.read(ctx.admin) end)
    assert length(few) == length(many)
  end
end
