# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.WordsTest do
  @moduledoc """
  What the admin pages say of the levels (#413): a closed level says what opens it in the numbers of
  the site's own rule, level 3 says what the engine does with it today, and no page speaks of
  "evidence" where a level is meant.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Coding.TaskChoices
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.Page

  @root "/admin/dashboard/automation"

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{admin: admin, state: %{current_user: admin, defaults: %{}, field_values: %{}}}
  end

  defp rule!(ctx, set) do
    values = Map.new(Trust.settings(), &{&1[:name], &1[:default]})

    {:ok, _saved} =
      StandIns.save_plugin_settings(
        ctx.admin,
        ctx.site.id,
        Trust.plugin(),
        Map.merge(values, set)
      )
  end

  defp card(options, level),
    do: options |> Enum.at(level - 1) |> Keyword.fetch!(:description) |> unmarked()

  # What a person reads on the page, without its markup.
  defp read(view), do: view |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

  describe "a closed level" do
    test "says what opens it, in the site's own numbers", ctx do
      rule!(ctx, %{"runs" => 30, "clean" => 20})
      options = WorkflowParts.new_level_options(ctx.state)

      assert for(option <- options, do: option[:disabled]) == [false, false, true, true]

      assert card(options, 3) =~
               "Opens after 30 runs at level 2, the last 20 all good. Then a person says yes."

      assert card(options, 4) =~
               "Level 3 comes first. Then 30 more runs at level 3, the last 20 all good, and a person says yes."

      rule!(ctx, %{"runs" => 8, "clean" => 1})

      assert ctx.state |> WorkflowParts.new_level_options() |> card(3) =~
               "Opens after 8 runs at level 2, the last one good."

      assert ctx.state |> WorkflowParts.new_level_options() |> card(4) =~
               "Then 8 more runs at level 3, the last one good"
    end

    test "says the same for a coding task", ctx do
      rule!(ctx, %{"runs" => 12, "clean" => 7})
      options = TaskChoices.levels(ctx.state)

      assert card(options, 2) == "Asks before outside or permanent steps"

      assert card(options, 3) ==
               "Opens after 12 runs at level 2, the last 7 all good. Then a person says yes."
    end

    test "the line under the cards has every number of the rule", ctx do
      rule!(ctx, %{"runs" => 12, "clean" => 7, "spread_days" => 1, "window_days" => 9})

      assert unmarked(WorkflowParts.new_level_note(ctx.state)) =~
               "after 12 runs at its level, the last 7 in a row good. The runs must spread over at least 1 day, and none may have failed in the last 9 days."
    end
  end

  test "level 3 says it does today what level 2 does, and one text stands for each level" do
    assert unmarked(Design.level(3).rule) == "Today the same as level 2"
    assert unmarked(Design.level(3).text) =~ "asks before outside or permanent steps, as level 2"

    for level <- Design.levels() do
      assert Page.level_text(level) == Design.level(level).text
      assert unmarked(Design.level(level).example) =~ "An email about a sale: "
    end
  end

  test "New workflow shows the cards with their help", ctx do
    {:ok, view, _html} = live(log_in(ctx.conn, ctx.admin), @root <> "/workflows")
    render_click(view, "new_workflow", %{})
    view |> element("[id^=new-workflow-form] [role=tab][data-step=trust]") |> render_click()

    rule = Trust.rule(ctx.site.id)
    level = "[id^=new-workflow-form] [data-role=gervaz-segmented-control]"

    assert has_element?(
             view,
             level <> " label[data-value='3']",
             words("Opens after #{rule.runs} runs at level 2")
           )

    assert has_element?(
             view,
             "[id^=new-workflow-form] [data-testid=choice-help] > summary",
             words("What is a good run, and who says yes?")
           )

    refute read(view) =~ ~r/evidence/i
  end

  test "the pages of the levels do not speak of evidence", ctx do
    %{workflow: workflow} = live_workflow(%{"type" => "manual"}, site: ctx.site)
    conn = log_in(ctx.conn, ctx.admin)

    {:ok, tab, _html} = live(conn, "#{@root}/workflows/#{workflow.id}?tab=trust")
    render_async(tab)
    tab |> element("[data-testid=trust-lower]") |> render_click()
    assert has_element?(tab, "[id^=workflow-lower-form]")
    assert read(tab) =~ "To go up again it needs"
    refute read(tab) =~ ~r/evidence/i

    {:ok, tab, _html} = live(conn, "#{@root}/workflows/#{workflow.id}?tab=trust")
    tab |> element("[data-testid=trust-raise-anyway]") |> render_click()
    assert has_element?(tab, "#workflow-raise-window", words("before its rule is met"))
    refute read(tab) =~ ~r/evidence/i

    {:ok, page, _html} = live(conn, @root <> "/trust")
    render_async(page)
    assert read(page) =~ "Today the same as level 2"
    refute read(page) =~ ~r/evidence/i
  end
end
