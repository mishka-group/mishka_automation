# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.BotUsesPageTest do
  @moduledoc """
  What a bot may do, on its page and on its team's (#59, #58), as the people who change it: its tools with their
  policies, a tool taken away and given back with Undo, a reply that is ready, and its level: asked for, given and lowered.
  Each as the site's admin and as a master on All sites; a reader finds no button.
  """

  # The page's host and the stand-in provider are the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.BotDesk,
    only: [answers: 2, bot!: 1, desk: 1, earned!: 1, hear!: 2, now: 1, team!: 2]

  alias MishkaAutomation.{Bot, BotTool, Provision, Wait}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.Routes

  @bots "admin:dashboard:automation:bots"
  @knowledge "admin:dashboard:automation:knowledge"
  @redirect "runtime:redirect:create"
  @search "knowledge.search"

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    # The CMS's own permissions are on every site; here a person who holds one brings it.
    create_user_with_permissions!(["admin:dashboard:runtime:redirect"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    ctx = Map.put(ctx, :admin, admin)
    master = log_in(build_conn_for_host(), create_user_with_permissions!(["*"]))

    Map.merge(desk(ctx), %{
      admin: admin,
      conn: log_in(build_conn_for_host(), admin),
      master: master
    })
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

  defp press(view, testid) do
    view |> element("[data-testid=#{testid}]") |> render_click()
    settled(view)
  end

  defp save(view, window, params) do
    view |> form("##{window} form", %{"form" => params}) |> render_submit()
    settled(view)
  end

  defp confirm(view, params \\ %{}) do
    render_click(view, "question_confirm", params)
    settled(view)
  end

  defp tools(bot, ctx) do
    BotTool
    |> Ash.read!(opts(ctx))
    |> Enum.filter(&(&1.bot_id == bot.id))
    |> Map.new(&{&1.name, &1.policy})
  end

  defp reader(ctx) do
    [@bots, @knowledge]
    |> create_user_with_permissions!(site_id: ctx.site.id)
    |> then(&log_in(build_conn_for_host(), &1))
  end

  defp lead(team), do: Ash.get!(Bot, now(team).lead_id, tenant: team.site_id, authorize?: false)

  describe "the tools of a bot" do
    test "are given in a window, change their policy at a press, and are taken away with Undo",
         ctx do
      bot = bot!(ctx)

      for conn <- [ctx.conn, ctx.master] do
        view = open(conn, Routes.bot_path(bot.id, "uses"))

        assert has_element?(
                 view,
                 "[data-testid=bot-tool][data-tool='#{@search}'][data-policy=alone]"
               )

        press(view, "bot-give-tool")

        view
        |> element("#bot-uses-window [data-testid=tools-pick-search]")
        |> render_change(%{"tools_q" => "redirect"})

        view
        |> element("#bot-uses-window [data-testid=tools-pick-row][data-tool='#{@redirect}']")
        |> render_click()

        save(view, "bot-uses-window", %{"why" => "It mends old links"})

        row = "[data-testid=bot-tool][data-tool='#{@redirect}']"
        assert has_element?(view, row <> "[data-policy=ask]", "It mends old links")
        assert tools(bot, ctx) == %{@search => :alone, @redirect => :ask}

        view |> element(row <> " button", "Never") |> render_click()
        settled(view)
        assert tools(bot, ctx)[@redirect] == :never

        view |> element(row <> " [data-testid=bot-tool-take]") |> render_click()
        confirm(view)
        assert Page.tool_names(bot) == [@search]

        view |> element("button", "Undo") |> render_click()
        settled(view)
        assert tools(bot, ctx)[@redirect] == :never
        assert has_element?(view, row, "It mends old links")

        view |> element(row <> " [data-testid=bot-tool-take]") |> render_click()
        confirm(view)
      end
    end

    test "are only read by whoever may not write", ctx do
      bot = bot!(ctx)
      view = ctx |> reader() |> open(Routes.bot_path(bot.id, "uses"))
      assert has_element?(view, "[data-testid=bot-tool]", "Runs alone")

      for part <- ~w(bot-give-tool bot-give-skill bot-tool-take bot-tool-policy),
          do: refute(has_element?(view, "[data-testid=#{part}]"), part)

      render_click(view, "do_take_tool", %{"id" => hd(Ash.read!(BotTool, opts(ctx))).id})
      assert Page.tool_names(bot) == [@search]
    end
  end

  describe "the memories it may read" do
    test "are picked one by one, and the last one taken away gives all of them back", ctx do
      bot = bot!(ctx)

      memory =
        MishkaAutomation.Test.Knowledge.memory!(ctx.site, name: "Shop", actor: ctx.admin)

      for conn <- [ctx.conn, ctx.master] do
        view = open(conn, Routes.bot_path(bot.id, "uses"))
        assert text(view, "bot-memories-all") =~ "Every memory shared with the site"
        press(view, "bot-give-memory")

        view
        |> element("#bot-uses-window [id^=search-select-][id$=-memory_id]")
        |> render_hook("relation_select", %{
          "filter" => "memory_id",
          "id" => memory.id,
          "label" => memory.name
        })

        save(view, "bot-uses-window", %{})
        assert now(bot).memories == [memory.id]
        assert has_element?(view, "[data-testid=bot-memory][data-memory='#{memory.id}']", "Shop")

        press(view, "bot-memory-drop")
        assert render(view) =~ "It is the last one it is kept to."
        confirm(view)
        assert now(bot).memories == []
        assert has_element?(view, "[data-testid=bot-memories-all]")
      end
    end
  end

  describe "a signal that wakes it" do
    test "is named on the overview, refused when it is no name, and taken away", ctx do
      bot = bot!(ctx)

      for conn <- [ctx.conn, ctx.master] do
        view = open(conn, Routes.bot_path(bot.id))
        press(view, "bot-give-signal")
        save(view, "bot-uses-window", %{"signals" => "Order paid!"})
        assert now(bot).signals == []
        assert has_element?(view, "#bot-uses-window form")
        save(view, "bot-uses-window", %{"signals" => "Order.paid"})
        assert now(bot).signals == ["order.paid"]
        assert text(view, "bot-signal") =~ "the signal order.paid comes"

        press(view, "bot-signal-drop")
        confirm(view)
        assert now(bot).signals == []
      end

      view = ctx |> reader() |> open(Routes.bot_path(bot.id))
      refute has_element?(view, "[data-testid=bot-give-signal]")
    end
  end

  describe "a rule to keep" do
    test "is given with Talk to it, shown with who gave it, and taken away with Undo", ctx do
      bot = bot!(ctx)

      for conn <- [ctx.conn, ctx.master] do
        view = open(conn, Routes.bot_path(bot.id, "uses"))
        refute has_element?(view, "[data-testid=bot-rule]")
        press(view, "bot-head-talk")
        save(view, "bot-talk-window", %{"text" => "Name prices with tax.", "kind" => "rule"})

        view = open(conn, Routes.bot_path(bot.id, "uses"))
        assert text(view, "bot-rule") =~ "Name prices with tax. Given by"
        press(view, "bot-rule-take")
        refute has_element?(view, "[data-testid=bot-rule]")
        view |> element("button", "Undo") |> render_click()
        settled(view)
        assert text(view, "bot-rule") =~ "Name prices with tax."
        press(view, "bot-rule-take")
      end
    end

    test "stands on the settings of its team, and a reader takes none away", ctx do
      team = team!(ctx, name: "Desk")
      MishkaAutomation.give_bot_rule!(%{team_id: team.id, text: "Say please."}, opts(ctx))

      view = open(ctx.conn, Routes.team_path(team.id, "settings"))
      assert text(view, "bot-rule") =~ "Say please."

      view = ctx |> reader() |> open(Routes.bot_path(lead(team).id, "uses"))
      assert text(view, "bot-rule") =~ "for the whole team"
      refute has_element?(view, "[data-testid=bot-rule-take]")
      [rule] = MishkaAutomation.Bots.Rules.all(now(team))
      render_click(view, "take_rule", %{"id" => rule.id})
      assert [_still] = MishkaAutomation.Bots.Rules.all(now(team))
    end
  end

  describe "a reply that is ready" do
    setup ctx do
      team = team!(ctx, name: "Desk")
      answers(ctx, "Fourteen days.")
      item = hear!(lead(team), %{asks_first: true})
      MishkaAutomation.Test.Engine.drain()
      %{team: team, item: now(item)}
    end

    test "is changed in its window, and sent after a question", ctx do
      view =
        open(
          ctx.conn,
          Routes.team_path(ctx.team.id, "mail") <> "&folder=person&item=#{ctx.item.id}"
        )

      press(view, "item-reword")
      assert has_element?(view, "#item-window textarea", "Fourteen days.")
      save(view, "item-window", %{"answer" => "Two weeks."})
      assert %{state: :draft, answer: "Two weeks."} = now(ctx.item)

      press(view, "item-send")
      assert view |> render() |> unmarked() =~ "This cannot be taken back."
      confirm(view)
      assert %{state: :answered, answer: "Two weeks."} = now(ctx.item)
    end

    test "is dropped by a master, and nothing is posted", ctx do
      view =
        open(
          ctx.master,
          Routes.team_path(ctx.team.id, "mail") <> "&folder=person&item=#{ctx.item.id}"
        )

      press(view, "item-drop")
      view |> render_submit("question_confirm", %{"reason" => "It has it"})
      settled(view)
      assert %{state: :closed, answer: nil} = now(ctx.item)
    end
  end

  describe "the level" do
    test "of a team is asked for with its evidence, given in Decisions, and lowered at once",
         ctx do
      team = team!(ctx, name: "Desk")
      view = open(ctx.conn, Routes.team_path(team.id, "budget"))
      assert has_element?(view, "[data-testid=level-step][data-level='2'][data-current=true]")
      refute has_element?(view, "[data-testid=level-ask]")
      assert text(view, "level-why-not") =~ "To ask for the next level it needs"

      earned!(lead(team))
      view = open(ctx.master, Routes.team_path(team.id, "budget"))
      press(view, "level-ask")
      assert text(view, "level-evidence") =~ "wakes at this level"
      save(view, "level-window", %{"why" => "A month without a wrong answer."})
      assert text(view, "level-why-not") =~ "It asked already"

      assert [%Wait{} = card] =
               Wait
               |> Ash.read!(action: :engine_read, tenant: ctx.site.id, authorize?: false)
               |> Enum.filter(&(&1.purpose == :level))

      MishkaAutomation.Scope.update(
        card,
        :answer,
        %{answer: %{"answer" => "approved"}, anyway: "Read"},
        ctx.admin
      )

      view = open(ctx.conn, Routes.team_path(team.id, "budget"))
      assert has_element?(view, "[data-testid=level-step][data-level='3'][data-current=true]")
      assert text(view, "level-move") =~ "went up to level 3"

      press(view, "level-lower")
      save(view, "level-window", %{"level" => "1", "why" => "Two answers were wrong"})
      assert %{level: 1} = now(team)
      assert %{level: 1} = lead(team)
      assert text(view, "level-move") =~ "Two answers were wrong"
      refute has_element?(view, "[data-testid=level-lower]")
    end

    test "of a bot stands on its settings, and a reader changes none", ctx do
      bot = ctx |> bot!() |> earned!()

      for conn <- [ctx.conn, ctx.master] do
        view = open(conn, Routes.bot_path(bot.id, "settings"))
        assert text(view, "level-card") =~ "Level 2"
        assert has_element?(view, "[data-testid=level-ask]")
        refute has_element?(view, "[data-testid=level-lower]")
      end

      team = team!(ctx, name: "Desk")
      view = ctx |> reader() |> open(Routes.team_path(team.id, "budget"))
      assert has_element?(view, "[data-testid=level-card]")

      for part <- ~w(level-ask level-lower),
          do: refute(has_element?(view, "[data-testid=#{part}]"), part)

      render_click(view, "level_lower", %{})
      refute has_element?(view, "#level-window form")
    end
  end
end
