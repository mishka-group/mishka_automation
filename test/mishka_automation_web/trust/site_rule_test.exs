# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.SiteRuleTest do
  @moduledoc """
  "Change the rule" on Autonomy levels: the drawer saves the site's rule as the plugin page does, the strip
  says it at once, the workflows with their own rule are named and do not move, and the activity log keeps
  who changed what. For a site's admin, a master on All sites and a person without the settings area.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{Scope, ToolChange}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.{Trust, TrustRule}
  alias MishkaAutomationWeb.People
  alias MishkaAutomationWeb.Trust.{Page, SiteRule}
  alias MishkaCmsCore.Activity.Query
  alias MishkaCmsCore.Runtime.States.SettingsState

  @path "/admin/dashboard/automation/trust"
  @drawer "#trust-rule-settings"

  setup :serve_localhost!

  setup %{site: site} do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)

    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    %{admin: admin, workflow: workflow}
  end

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp drawer!(view) do
    view |> element("[data-testid=trust-rule-change]") |> render_click()
    render_async(view)
    view
  end

  defp save(view, values) do
    view
    |> form("[id^=trust-rule-form] form", %{"form" => %{"values" => values}})
    |> render_submit()

    view
  end

  defp lines(site_id) do
    ToolChange
    |> Ash.Query.filter(kind == :plugin_settings and is_nil(site_id) == ^is_nil(site_id))
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp own!(workflow, person) do
    rule = %{runs: 50, in_a_row: 40, drop_after: 1, drop_checks: 1}
    {:ok, set} = Scope.update(workflow, :set_trust_rule, %{rule: rule}, person)
    set
  end

  test "a site's admin changes it in the drawer; the strip and the activity log say so", ctx do
    own!(ctx.workflow, ctx.admin)
    view = ctx.conn |> log_in(ctx.admin) |> open() |> drawer!()

    assert has_element?(view, @drawer, words("For this site only."))
    assert has_element?(view, "[data-testid=trust-rule-own-count][data-count='1']")

    assert has_element?(
             view,
             "a[data-testid=trust-rule-own-workflow][href*='#{ctx.workflow.id}'][href*='tab=trust']",
             words(ctx.workflow.name)
           )

    save(view, %{"runs" => "4000"})
    assert has_element?(view, @drawer, words("Use a whole number between 5 and 500."))
    assert lines(ctx.site.id) == []

    save(view, %{"runs" => "45", "clean" => "12"})
    assert has_element?(view, "[data-testid=trust-rule-line]", "45")
    assert %{runs: 45, in_a_row: 12} = Trust.rule(ctx.site.id)
    assert Trust.rule_of(reload(ctx.workflow)).runs == 50

    assert [line] = lines(ctx.site.id)
    assert {line.tool, line.by_id} == {"plugin:" <> Trust.plugin(), ctx.admin.id}
    assert unmarked(line.reason) =~ "Runs at its level before it may ask to go up: 4 to 45."

    assert [entry] = activity(ctx.site.id)

    assert unmarked(entry.message) =~
             "The settings of Autonomy levels were changed. Runs at its level"

    assert entry.link =~ "settings/plugins/mishka_automation_trust"
  end

  test "more runs in a row than runs are refused in the words of a workflow's own rule, for both",
       ctx do
    for {conn, site_id} <- [{log_in(ctx.conn, ctx.admin), ctx.site.id}, {ctx.conn, nil}] do
      before = Trust.rule(site_id)
      view = conn |> open() |> drawer!() |> save(%{"runs" => "40", "clean" => "45"})

      assert has_element?(
               view,
               @drawer <> " [data-key=clean] [role=alert]",
               words(TrustRule.row_over_runs())
             )

      assert {Trust.rule(site_id), lines(site_id)} == {before, []}

      save(view, %{"runs" => "40", "clean" => "40"})
      assert %{runs: 40, in_a_row: 40} = Trust.rule(site_id)
    end
  end

  test "each change of it stands in the level history, under Rule, as it happens", ctx do
    conn = log_in(ctx.conn, ctx.admin)
    view = conn |> open() |> drawer!()
    save(view, %{"runs" => "45", "clean" => "12"})
    view |> drawer!() |> save(%{"runs" => "50", "clean" => "12"})

    history = open(conn, @path <> "?tab=history&kind=rule")
    render_async(history)
    assert has_element?(history, "[data-testid=trust-history-chip-rule][data-count='2']")

    row = "#trust-history [data-testid=trust-history-row][data-kind=rule]"
    assert has_element?(history, row, words("The site's rule"))
    assert has_element?(history, row, words("before it may ask to go up: 45 to 50."))
    assert has_element?(history, row, "By you")
    assert has_element?(history, row, words("before it may ask to go up: 4 to 45."))

    # Another's change comes in by itself, with who made it.
    {:ok, _saved} =
      StandIns.save_plugin_settings(
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id),
        ctx.site.id,
        Trust.plugin(),
        Map.merge(SiteRule.values(ctx.admin), %{"runs" => 60})
      )

    render_async(history)
    assert has_element?(history, row, words("before it may ask to go up: 50 to 60."))

    other = create_site!(name: "shop")
    person = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert {:ok, %{counts: %{rule: 0}}} = Page.history_counts(person)

    assert %{entries: entries} =
             People.Page.activity(ctx.admin, ctx.site.id, "change", 0, ctx.admin)

    assert Enum.count(entries, &(&1.text == "Changed the site's rule for levels")) == 2
  end

  test "a save that changes nothing leaves no line", ctx do
    view = ctx.conn |> log_in(ctx.admin) |> open() |> drawer!()
    save(view, %{"runs" => "45", "clean" => "12"})
    view |> drawer!() |> save(%{"runs" => "45", "clean" => "12"})
    assert [_one] = lines(ctx.site.id)
  end

  test "a master on All sites changes the default of every site, and sees each site's own rules",
       ctx do
    own!(ctx.workflow, ctx.admin)
    view = ctx.conn |> open() |> drawer!()

    assert has_element?(view, @drawer, words("The default of every site."))
    assert has_element?(view, "[data-testid=trust-rule-own-workflow]", words(ctx.site.name))
    assert has_element?(view, "[data-testid=trust-rule-own-count][data-count='1']")

    save(view, %{"runs" => "60", "clean" => "12"})
    assert Trust.rule(nil).runs == 60
    assert Trust.rule(ctx.site.id).runs == 60
    assert [%{site_id: nil}] = lines(nil)
  end

  test "another site's admin sees none of its workflows", ctx do
    own!(ctx.workflow, ctx.admin)
    other = create_site!(name: "shop")
    person = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert {:ok, %{count: 0, shown: []}} = MishkaAutomationWeb.Trust.SiteRule.own(person)
  end

  test "a person without the settings area reads the strip only, and a forged press opens nothing",
       ctx do
    person =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    view = ctx.conn |> log_in(person) |> open()
    assert has_element?(view, "[data-testid=trust-rule-line]")
    refute has_element?(view, "[data-testid=trust-rule-change]")
    render_click(view, "rule_settings", %{})
    refute has_element?(view, @drawer)
  end

  defp reload(workflow),
    do:
      Ash.get!(MishkaAutomation.Workflow, workflow.id,
        tenant: workflow.site_id,
        authorize?: false
      )

  # What the core's activity log shows of the site.
  defp activity(site_id) do
    %{site_id: site_id, limit: 20}
    |> Query.page()
    |> Enum.filter(&(&1.action == :tool_plugin_settings))
  end
end
