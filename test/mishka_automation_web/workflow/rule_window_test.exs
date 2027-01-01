# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.RuleWindowTest do
  @moduledoc """
  The rule on a workflow's Trust tab: the card says the site's or its own with the site's beside it, the window
  takes what the person may set, and "Use the site's rule" gives the site's back in one press; for the site's
  owner, a master, a publisher and a person who only reads.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @root "/admin/dashboard/automation/workflows"
  @areas ["admin:dashboard:automation:workflow", "admin:dashboard:automation:project"]
  @card "[data-testid=workflow-trust-rule]"
  @window "#trust-rule-window"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, project: project, workflow: workflow} =
      live_workflow(%{"type" => "manual"}, site: site)

    values =
      Trust.settings()
      |> Map.new(&{&1[:name], &1[:default]})
      |> Map.merge(%{"runs" => 30, "clean" => 20, "drop" => 3, "drop_checks" => 3})

    {:ok, _saved} = StandIns.save_plugin_settings(admin, site.id, Trust.plugin(), values)
    %{admin: admin, project: project, workflow: workflow}
  end

  defp member!(ctx, role) do
    person = create_user_with_permissions!(@areas, site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: person.id, role: role},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    person
  end

  defp open(ctx, person) do
    conn = log_in(build_conn_for_host(), person)
    {:ok, view, _html} = live(conn, "#{@root}/#{ctx.workflow.id}?tab=trust")
    view
  end

  defp window!(view) do
    view |> element("[data-testid=trust-rule-set]") |> render_click()
    view
  end

  defp save(view, values) do
    view |> form("[id^=workflow-rule-form] form", %{"form" => values}) |> render_submit()
    view
  end

  defp rule(ctx),
    do:
      Ash.get!(MishkaAutomation.Workflow, ctx.workflow.id,
        tenant: ctx.site.id,
        authorize?: false
      ).trust_rule

  @easier %{"runs" => "8", "in_a_row" => "8", "drop_after" => "1", "drop_checks" => "3"}

  test "the owner and a master set an easier one with why; the card says both, and one press gives the site's back",
       ctx do
    for person <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      view = open(ctx, person)
      assert has_element?(view, @card <> "[data-own=false]", words("It uses the site's rule."))

      assert has_element?(
               view,
               "[data-testid=trust-rule-up]",
               words("30 runs at its level, the last 20 in a row good")
             )

      assert has_element?(
               view,
               "[data-testid=trust-rule-down]",
               words("3 failed runs in a row, or 3 runs in a row held by a check")
             )

      refute has_element?(view, "[data-testid=trust-rule-site]")

      view |> window!() |> save(@easier)
      assert has_element?(view, @window, words("Say why: its rule gets easier than the site's."))
      assert rule(ctx) == nil

      save(view, Map.put(@easier, "reason", "A small digest"))
      assert has_element?(view, @card <> "[data-own=true]", words("Own rule"))

      assert has_element?(
               view,
               "[data-testid=trust-rule-up]",
               words("8 runs at its level (site: 30), the last 8 in a row good (site: 20)")
             )

      assert has_element?(
               view,
               "[data-testid=trust-rule-down]",
               words("1 failed run (site: 3), or 3 runs in a row held by a check (site: 3)")
             )

      assert has_element?(view, "[data-testid=trust-check]", words("(needs 8)"))

      view |> element("[data-testid=trust-rule-site]") |> render_click()
      assert has_element?(view, @card <> "[data-own=false]")
      assert unmarked(render(view)) =~ "rule again: 30 runs at its level"
      assert rule(ctx) == nil
    end
  end

  test "a publisher's window takes the site's numbers or stricter ones only", ctx do
    view = ctx |> open(member!(ctx, :publisher)) |> window!()

    assert has_element?(view, @window, words("The site's: 30. Use this or more."))
    assert has_element?(view, @window, words("The site's: 3. Use this or fewer."))

    save(view, Map.put(@easier, "reason", "Please"))
    assert has_element?(view, @window, words("must be 30 or more"))
    assert rule(ctx) == nil

    save(view, %{"runs" => "40", "in_a_row" => "25", "drop_after" => "2", "drop_checks" => "1"})
    assert has_element?(view, @card <> "[data-own=true]")
    assert %{"runs" => 40, "drop_checks" => 1} = rule(ctx)
  end

  test "the card says the days and what a good run is in the words of New workflow", ctx do
    view = open(ctx, ctx.admin)
    help = WorkflowParts.level_help()

    assert has_element?(
             view,
             @card <> " [data-testid=trust-rule-days]",
             words(
               "The runs must spread over at least 1 day, and none may have failed in the last 7 days."
             )
           )

    assert %{current_user: ctx.admin, defaults: %{}, field_values: %{}}
           |> WorkflowParts.new_level_note()
           |> String.ends_with?(WorkflowParts.days_words(Trust.rule(ctx.site.id)))

    assert has_element?(view, "[data-testid=trust-rule-help] > summary", words(help.title))
    assert has_element?(view, "[data-testid=trust-rule-help] > p", words(help.text))
  end

  test "while it is failing the window says no number can be easier", ctx do
    Ash.Seed.seed!(MishkaAutomation.Run, %{
      site_id: ctx.site.id,
      workflow_id: ctx.workflow.id,
      number: 1,
      started_by_kind: :signal,
      state: :failed
    })

    view = ctx |> open(ctx.admin) |> window!()
    assert has_element?(view, "[data-testid=trust-rule-failing]")

    save(view, Map.put(@easier, "reason", "Trust me"))
    assert has_element?(view, @window, words("It is failing now. Fix it first."))
    assert rule(ctx) == nil
  end

  test "a person who may not change its settings reads the card, and a forged press changes nothing",
       ctx do
    view = open(ctx, member!(ctx, :viewer))
    assert has_element?(view, @card, words("It uses the site's rule."))
    refute has_element?(view, "[data-testid=trust-rule-set]")

    render_click(view, "own_rule", %{})
    refute has_element?(view, @window)
    render_click(view, "own_rule_site", %{})
    assert rule(ctx) == nil
  end
end
