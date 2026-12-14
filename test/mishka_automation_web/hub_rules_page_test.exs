# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRulesPageTest do
  @moduledoc """
  The hub card "What an agent may do" (#193, stage 6): its boxes are the door's verdict, a tool
  that asks carries a pill, a tool kept for a person leaves the boxes for the Only a person lines,
  Never is counted, and the rules are added and taken away (with why) from the card by a site
  admin for the site and by a master for every site, a master's rule locked on the site; every
  change shows on an open page without a reload.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubRules, HubTools}
  alias MishkaCmsCore.Agent.Operation

  @update "hub_test:project:update"

  setup do
    on_exit(fn -> Kept.forget(nil) end)
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
  end

  defp tool_in(view, box, name),
    do:
      has_element?(
        view,
        "[data-testid=hub-workflows-#{box}] [data-testid=hub-workflow-tool][href$='#{URI.encode(name, &URI.char_unreserved?/1)}']"
      )

  defp rule_row(id), do: "#hub-rules-table_hub_rules-#{id}"
  defp act(id, event), do: rule_row(id) <> " [phx-value-event=#{event}]"

  defp add(view, params) do
    view |> element("[data-testid=hub-rule-add]") |> render_click()
    render_async(view)
    view |> form("[id^=hub-rule-form] form") |> render_submit(%{"form" => params})
  end

  test "the boxes are the verdict: an Ask pill, a person's line, Never counted", ctx do
    :ok = plug_in("hub:rules", HubRules)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    show_all(view, "see")
    show_all(view, "person")

    assert tool_in(view, "see", "hub_test:project:read")

    refute has_element?(
             view,
             "[data-testid=hub-workflow-tool][href*='hub_test%3Aproject%3Acreate']"
           )

    assert has_element?(view, "[data-testid=hub-only-person-line]", "Add a project")

    assert has_element?(
             view,
             "[data-testid=hub-only-person-line]",
             "Publish a version of a workflow"
           )

    assert has_element?(view, "[data-testid=hub-workflow-asks]")
    assert has_element?(view, "[data-testid=hub-agent-never]")
  end

  test "a site admin adds a rule for the site and takes it away with why, live", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    :ok = Rules.follow(ctx.site.id)

    add(view, %{"tools" => [@update], "cap" => "never"})
    assert_receive {:hub_rules, _site, :site}
    render_async(view)

    assert [%{tool: @update, cap: :never, id: id}] = Kept.own(ctx.site.id, :site)
    assert has_element?(view, rule_row(id) <> " [data-testid=hub-rule-tool]", @update)
    assert has_element?(view, rule_row(id) <> " [data-testid=hub-rule-source][data-source=site]")
    refute has_element?(view, rule_row(id) <> " [data-testid=hub-rule-locked]")
    assert has_element?(view, act(id, "hub_rule_edit"))

    view |> element(act(id, "hub_rule_ask_remove")) |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Agents may update again"})
    assert_receive {:hub_rules, _site, :site}
    render_async(view)

    refute has_element?(view, rule_row(id))
    assert Kept.own(ctx.site.id, :site) == []

    assert [%{archived_at: %DateTime{}}] =
             Ash.read!(MishkaAutomation.HubRule,
               action: :archived,
               tenant: ctx.site.id,
               authorize?: false
             )
  end

  test "Edit changes what a site rule does, a looser change says why, and Put back returns a rule taken away",
       ctx do
    {:ok, rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)

    view |> element(act(rule.id, "hub_rule_edit")) |> render_click()
    render_async(view)
    assert has_element?(view, "[id^=hub-rule-form] form")
    assert render(view) =~ "Change a rule"

    html =
      view |> form("[id^=hub-rule-form] form") |> render_submit(%{"form" => %{"cap" => "ask"}})

    assert html =~ "Say why"
    assert [%{cap: :never}] = Kept.own(ctx.site.id, :site)

    view
    |> form("[id^=hub-rule-form] form")
    |> render_submit(%{"form" => %{"cap" => "ask", "reason" => "Agents ask first now"}})

    assert [%{id: id, cap: :ask}] = Kept.own(ctx.site.id, :site)
    assert id == rule.id

    :ok = Rules.remove(ctx.site_admin, ctx.site.id, id, "Not needed")
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)
    refute has_element?(view, rule_row(id))

    view
    |> element("#hub-rules-table [phx-click=archive_filter][phx-value-status=archived]")
    |> render_click()

    render_async(view)
    view |> element(act(id, "hub_rule_restore")) |> render_click()
    assert render(view) =~ "The rule is back"
    assert [%{id: ^id, cap: :ask}] = Kept.own(ctx.site.id, :site)
  end

  test "the rules table finds a rule by its tool", ctx do
    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})

    {:ok, _rule} =
      Rules.add(ctx.site_admin, ctx.site.id, %{tool: "hub_test:project:read", cap: :ask})

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)

    view |> form("#hub-rules-table_hub_rules-filter") |> render_change(%{"q" => "update"})
    render_async(view)

    assert has_element?(view, "#hub-rules-table [data-testid=hub-rule-tool]", @update)

    refute has_element?(
             view,
             "#hub-rules-table [data-testid=hub-rule-tool]",
             "hub_test:project:read"
           )
  end

  test "a person's rule with no line on many tools is refused under the field", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)

    html = add(view, %{"every" => "true", "cap" => "person", "line" => ""})
    assert html =~ "Say what a person does"
    assert Kept.own(ctx.site.id, :site) == []
  end

  test "a master on All sites adds a rule for every site; the site's admin sees it locked",
       ctx do
    master =
      MishkaCmsCore.Test.Admin.create_admin(
        "rules-#{System.unique_integer([:positive])}@example.com"
      )

    conn = MishkaCmsCore.Test.Admin.log_in(MishkaCmsCore.Test.Admin.build_conn_for_host(), master)
    {:ok, master_view, _html} = open_hub(conn)
    {:ok, site_view, _html} = open_hub(ctx.site_admin_conn)
    :ok = Rules.follow(ctx.site.id)

    html = add(master_view, %{"every" => "true", "cap" => "ask"})
    assert html =~ "For every site"
    assert_receive {:hub_rules, nil, :master}
    render_async(site_view)

    assert [%{source: :master, id: id}] = Kept.own(nil, :master)
    {:ok, site_view, _html} = open_hub(ctx.site_admin_conn)
    render_async(site_view)

    assert has_element?(
             site_view,
             rule_row(id) <>
               " [data-testid=hub-rule-source][data-source=master] [data-testid=hub-rule-locked]"
           )

    refute has_element?(site_view, act(id, "hub_rule_ask_remove"))
    refute has_element?(site_view, act(id, "hub_rule_edit"))

    render_async(master_view)
    assert has_element?(master_view, act(id, "hub_rule_edit"))
    refute has_element?(master_view, rule_row(id) <> " [data-testid=hub-rule-locked]")
  end

  test "the extensions' rules, the hub's defaults among them, are listed with their source and locked",
       ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)
    row = "[data-testid=hub-rule][data-tool='*:*:clear_secret']"

    rows = fn ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=hub-rules-plugged] [data-testid=hub-rule]")
      |> Enum.count()
    end

    first = MishkaAutomationWeb.Hub.Sections.first_rows()

    assert rows.() == first
    assert has_element?(view, "[data-testid=hub-agent-shown][data-box=plugged]")
    show_all(view, "plugged")
    assert rows.() > first

    view
    |> element("[data-testid=hub-agent-shown][data-box=plugged] [data-testid=hub-agent-less]")
    |> render_click()

    assert rows.() == first
    show_all(view, "plugged")

    assert has_element?(view, row, "An extension")
    assert has_element?(view, row <> " [data-testid=hub-rule-locked]")
    refute has_element?(view, row <> " [data-testid=hub-rule-remove]")
  end

  test "a master on a site adds a rule for that site only", ctx do
    {:ok, view, _html} = open_hub(ctx.master_conn)
    :ok = Rules.follow(ctx.site.id)
    site_id = ctx.site.id

    add(view, %{"every" => "true", "cap" => "ask"})
    assert_receive {:hub_rules, ^site_id, :site}
    assert [%{source: :site, tool: "*"}] = Kept.own(site_id, :site)
    assert Kept.own(nil, :master) == []
  end

  test "a plugin of hub:rules started shows on an open page", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=hub-only-person-line]", "Add a project")

    :ok = Rules.follow(ctx.site.id)
    :ok = plug_in("hub:rules", HubRules)
    assert_receive %{channel: "event", status: :purge_create, data: "hub:rules"}
    render_async(view)
    show_all(view, "person")

    assert has_element?(view, "[data-testid=hub-only-person-line]", "Add a project")
  end
end
