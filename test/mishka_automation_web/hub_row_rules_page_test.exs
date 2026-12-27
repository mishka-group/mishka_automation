# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRowRulesPageTest do
  @moduledoc """
  The Rules tab of one MCP's page and of one key's page (#193, stage 8): each shows the row's own
  rules, Read only first; a site admin and a master add one through the Rules window, change it
  with Edit and take it away with why; a rule taken away waits under Archived, with Restore and
  Delete permanently; the MCP's Tools tab then shows the verdict for an agent on it; a built-in
  MCP is read only; a change shows on the open page without a reload.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.{Rule, Rules}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.{HubClient, HubMcp, HubRule, ToolChange}
  alias MishkaAutomation.Test.Hub
  alias MishkaCmsCore.Test.Factory

  @read "workflows.read"
  @draft "workflows.draft"

  defp mcp!(ctx, attrs) do
    {actor, attrs} = Keyword.pop(attrs, :actor, ctx.site_admin)
    Hub.hub_mcp!(attrs ++ [actor: actor, tenant: ctx.site.id])
  end

  defp add(view, params) do
    view |> element("[data-testid=hub-row-rule-add]") |> render_click()
    render_async(view)
    view |> form("[id^=hub-rule-form] form") |> render_submit(%{"form" => params})
  end

  @filter "#hub-row-rules-table_hub_row_rules-filter"

  defp row(id), do: "#hub-row-rules-table_hub_row_rules-#{id}"
  defp act(id, event), do: row(id) <> " [phx-value-event=#{event}]"
  defp take_away(id), do: act(id, "hub_row_rule_ask_remove")

  defp rules_of(%HubMcp{id: id}, _site_id),
    do: {:mcp, id} |> Kept.of_row() |> Enum.map(&Rule.kept/1)

  defp rules_of(%HubClient{id: id}, _site_id),
    do: {:key, id} |> Kept.of_row() |> Enum.map(&Rule.kept/1)

  defp archived(owner, site_id) do
    HubRule
    |> Ash.Query.for_read(:archived, owner, tenant: site_id, authorize?: false)
    |> Ash.read!()
  end

  test "a site admin adds a rule on an MCP; its Tools tab shows the verdict; Take away asks why",
       ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    :ok = Rules.follow(ctx.site.id)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    assert has_element?(view, "[data-testid=hub-row-rules][data-row=mcp]")
    assert has_element?(view, "[data-testid=hub-rules-fold][data-alone]")

    refute has_element?(view, "#hub-row-rules-table-total"), "it counts nothing"
    assert has_element?(view, "[data-testid=hub-row-rules-table]", "No rule of its own yet")

    add(view, %{"tools" => [@draft], "cap" => "never"})
    assert_receive {:hub_rules, _site, :mcp}
    assert [%{"tool" => @draft, "cap" => "never", "id" => id}] = rules_of(mcp, ctx.site.id)
    render_async(view)
    assert has_element?(view, row(id) <> " [data-testid=hub-rule-tool]", @draft)
    assert has_element?(view, row(id) <> " [data-testid=hub-rule-cap][data-cap=never]")
    assert has_element?(view, row(id) <> " [data-testid=hub-rule-source][data-source=own]")

    {:ok, tools, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "tools")

    assert has_element?(
             tools,
             "[data-testid=hub-mcp-tool][data-tool='#{@draft}'] [data-testid=hub-mcp-tool-policy][data-cap=never]"
           )

    view |> element(take_away(id)) |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert [%{"id" => ^id}] = rules_of(mcp, ctx.site.id)

    view |> element(take_away(id)) |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Drafts are fine here"})
    assert_receive {:hub_rules, _site, :mcp}
    assert rules_of(mcp, ctx.site.id) == []
  end

  test "the count of what an agent gets follows each rule added and taken away", ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    {:ok, other, _html} = open_hub(ctx.master_conn, :mcp, mcp, tab: "rules", site: ctx.site.id)

    gets = fn count ->
      for page <- [view, other] do
        # The page counts again on a message of its own, after the one of the rule.
        render(page)
        render_async(page)
        assert has_element?(page, "[data-testid=hub-row-rules-gets][data-count='#{count}']")
      end
    end

    gets.(2)
    add(view, %{"tools" => [@draft], "cap" => "never"})
    [%{"id" => id}] = rules_of(mcp, ctx.site.id)
    gets.(1)

    view |> element(take_away(id)) |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Drafts are fine here"})
    gets.(2)
  end

  test "a site's admin lets a key change what is live, with why, and turns it off; the badge and the log follow",
       ctx do
    key = hub_key!(ctx, name: "prices", group: "dev", read_only: false)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, key, tab: "rules")
    {:ok, other, _html} = open_hub(ctx.master_conn, :client, key, tab: "rules")
    switch = "[data-testid=hub-live-alone-switch]"
    badge = "[data-testid=hub-live-alone-badge]"

    assert has_element?(view, switch <> "[aria-checked=false]")
    refute has_element?(view, badge)
    said = "To publish something, to take it off the site or to delete it still asks."
    assert view |> element("[data-testid=hub-live-alone]") |> render() =~ said

    # The switch and its question say it with the same sentence.
    asks = fn -> view |> render() |> String.split(said) |> length() end
    before = asks.()
    view |> element(switch) |> render_click()
    assert asks.() > before
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert has_element?(view, switch <> "[aria-checked=false]")

    # A why too long asks again with the typed text.
    long = String.duplicate("prices ", 50)
    render_submit(view, "question_confirm", %{"reason" => long})
    assert render(view) =~ "prices prices"
    assert has_element?(view, switch <> "[aria-checked=false]")

    settled(other, fn ->
      render_submit(view, "question_confirm", %{"reason" => "It keeps our prices"})
    end)

    for page <- [view, other] do
      assert has_element?(page, switch <> "[aria-checked=true]")
      assert has_element?(page, badge)
    end

    settled(view, fn -> other |> element(switch) |> render_click() end)
    assert has_element?(view, switch <> "[aria-checked=false]")
    refute has_element?(view, badge)
  end

  test "a key that only reads has no such switch, and who may not give the key more may not turn it on",
       ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "rules")
    refute has_element?(view, "[data-testid=hub-live-alone]")

    # Its own Read only is off, and its MCP only reads: one in code, and one the site made.
    mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: true)

    for {name, group} <- [{"built", "read"}, {"made", "shop"}],
        conn <- [ctx.site_admin_conn, ctx.master_conn] do
      name = "#{name}-#{System.unique_integer([:positive])}"
      reads = hub_key!(ctx, name: name, group: group, read_only: false)
      {:ok, view, _html} = open_hub(conn, :client, reads, tab: "rules")
      assert has_element?(view, "[data-testid=hub-row-rules]")
      refute has_element?(view, "[data-testid=hub-live-alone]")
      render_click(view, "hub_live_alone", %{"reason" => "Please"})
      refute Ash.get!(HubClient, reads.id, tenant: ctx.site.id, authorize?: false).live_alone
    end

    holder = Factory.create_user_with_permissions!(["*"], site_id: ctx.site.id)
    key = hub_key!(ctx, actor: holder, name: "theirs", group: "dev", read_only: false)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, key, tab: "rules")
    assert has_element?(view, "[data-testid=hub-live-alone-switch][disabled]")

    render_click(view, "hub_live_alone", %{"reason" => "Please"})
    refute has_element?(view, "[data-testid=hub-live-alone-badge]")

    assert %{live_alone: false} =
             Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false)
  end

  test "a paused MCP keeps its own Never on its Tools tab, and nobody gets its tools", ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    :ok = Rules.follow(ctx.site.id)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    add(view, %{"tools" => [@draft], "cap" => "never"})
    assert_receive {:hub_rules, _site, :mcp}

    mcp
    |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.site_admin, tenant: ctx.site.id)
    |> Ash.update!()

    {:ok, tools, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "tools")
    assert has_element?(tools, "[data-testid=hub-mcp-state][data-state=paused]")

    assert has_element?(
             tools,
             "[data-testid=hub-mcp-tool][data-tool='#{@draft}'] [data-testid=hub-mcp-tool-policy][data-cap=never]"
           )

    {:ok, page} = MishkaAutomation.Hub.Page.McpPage.read(ctx.site_admin, "shop")
    assert page.paused? and page.group.key == "shop"

    assert Enum.all?(
             MishkaAutomation.Hub.Page.McpPage.what_gets(page, ctx.site_admin),
             &(&1.gets == :no and &1.why == :paused)
           )
  end

  test "an MCP's rule taken away waits under Archived; Restore brings it back, Delete removes it",
       ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    add(view, %{"tools" => [@draft], "cap" => "never"})
    assert [%{"id" => id}] = rules_of(mcp, ctx.site.id)
    render_async(view)

    view |> element(take_away(id)) |> render_click()
    assert render(view) =~ "It waits under Archived, where it can be restored."
    render_submit(view, "question_confirm", %{"reason" => "Drafts are fine"})
    assert rules_of(mcp, ctx.site.id) == []
    assert [%{id: ^id}] = archived(%{mcp_id: mcp.id}, ctx.site.id)
    assert archived(%{}, ctx.site.id) == []

    view |> form(@filter) |> render_change(%{"from" => "taken_away"})
    render_async(view)

    assert has_element?(
             view,
             row(id) <> " [data-testid=hub-rule-source][data-source=taken_away]",
             "This MCP"
           )

    view |> element(act(id, "hub_row_rule_restore")) |> render_click()
    assert render(view) =~ "The rule is back"
    assert [%{"id" => ^id, "cap" => "never"}] = rules_of(mcp, ctx.site.id)

    :ok = Rules.Row.remove(ctx.site_admin, {:mcp, mcp.id}, id, "Not needed")
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    view |> form(@filter) |> render_change(%{"from" => "taken_away"})
    render_async(view)

    view |> element(act(id, "hub_row_rule_ask_permanent_destroy")) |> render_click()
    assert render(view) =~ "This cannot be taken back"
    render_submit(view, "question_confirm", %{})
    assert render(view) =~ "deleted permanently"
    assert archived(%{mcp_id: mcp.id}, ctx.site.id) == []

    assert [:rule_deleted, :rule_removed, :rule_restored, :rule_removed, :rule_added] =
             ToolChange
             |> Ash.Query.sort(id: :desc)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.map(& &1.kind)
  end

  test "Restore under Archived, then Clear filters, lists the rule back on its own tab", ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, [rule]} = Rules.Row.add(ctx.site_admin, {:mcp, mcp.id}, [%{tool: @draft, cap: :never}])
    :ok = Rules.Row.remove(ctx.site_admin, {:mcp, mcp.id}, rule.id, "Not needed")
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    view |> form(@filter) |> render_change(%{"from" => "taken_away"})
    render_async(view)

    view |> element(act(rule.id, "hub_row_rule_restore")) |> render_click()
    assert render(view) =~ "The rule is back"
    render_async(view)
    refute has_element?(view, row(rule.id))

    assert has_element?(view, "[id^=hub-row-rules-table] button[type=reset]", "Clear filters")
    view |> form(@filter) |> render_change(%{"_target" => ["reset"]})
    render_async(view)

    assert has_element?(view, act(rule.id, "hub_row_rule_edit"))
    refute render(view) =~ "No rule of its own yet"
  end

  test "a why over 500 characters on Take away or Edit is refused under it, and the text stays",
       ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, [rule]} = Rules.Row.add(ctx.site_admin, {:mcp, mcp.id}, [%{tool: @draft, cap: :never}])
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    render_async(view)
    long = String.duplicate("a", 501)

    view |> element(take_away(rule.id)) |> render_click()
    html = render_submit(view, "question_confirm", %{"reason" => long})

    assert has_element?(
             view,
             "[data-role=admin-question] [role=alert]",
             "500 characters or fewer"
           )

    assert has_element?(view, "[data-role=admin-question-reason]", long)
    refute html =~ "It could not be taken away"
    assert [%{"id" => id}] = rules_of(mcp, ctx.site.id)
    assert id == rule.id

    render_submit(view, "question_confirm", %{"reason" => "Drafts are fine"})
    assert rules_of(mcp, ctx.site.id) == []

    view |> form(@filter) |> render_change(%{"from" => "taken_away"})
    render_async(view)
    view |> element(act(rule.id, "hub_row_rule_restore")) |> render_click()
    view |> form(@filter) |> render_change(%{"from" => ""})
    render_async(view)

    view |> element(act(rule.id, "hub_row_rule_edit")) |> render_click()
    render_async(view)

    html =
      view
      |> form("[id^=hub-rule-form] form")
      |> render_submit(%{"form" => %{"cap" => "ask", "reason" => long}})

    assert html =~ "500 characters or fewer"
    assert render(view) =~ "Change a rule"
    assert has_element?(view, ~s([id^=hub-rule-form] [name="form[reason]"][value="#{long}"]))
    assert [%{"cap" => "never"}] = rules_of(mcp, ctx.site.id)
  end

  test "Edit changes what an MCP's rule does, and a looser change says why", ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, [rule]} = Rules.Row.add(ctx.site_admin, {:mcp, mcp.id}, [%{tool: @draft, cap: :never}])
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    render_async(view)

    view |> element(act(rule.id, "hub_row_rule_edit")) |> render_click()
    render_async(view)
    assert render(view) =~ "Change a rule"

    html =
      view |> form("[id^=hub-rule-form] form") |> render_submit(%{"form" => %{"cap" => "ask"}})

    assert html =~ "Say why"
    assert [%{"cap" => "never"}] = rules_of(mcp, ctx.site.id)

    view
    |> form("[id^=hub-rule-form] form")
    |> render_submit(%{
      "form" => %{
        "cap" => "ask",
        "why" => "Drafts wait for a person",
        "reason" => "Agents ask first now"
      }
    })

    assert render(view) =~ "The rule was changed"

    assert [%{"id" => id, "cap" => "ask", "line" => "Drafts wait for a person"}] =
             rules_of(mcp, ctx.site.id)

    assert id == rule.id
    render_async(view)

    assert has_element?(
             view,
             row(id) <> " [data-testid=hub-rule-line]",
             "Drafts wait for a person"
           )
  end

  test "an MCP's Rules tab folds the site's rules, locked, under its own", ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @draft, cap: :never})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")

    refute has_element?(view, row(rule.id))
    view |> element("[data-testid=hub-rules-fold][data-kind=more]") |> render_click()
    render_async(view)

    assert has_element?(
             view,
             row(rule.id) <>
               " [data-testid=hub-rule-source][data-source=site] [data-testid=hub-rule-locked]"
           )

    refute has_element?(view, take_away(rule.id))
  end

  test "a read-only MCP shows Read only first; a built-in MCP has no Add a rule", ctx do
    mcp = mcp!(ctx, key: "quiet", name: "Quiet", tools: [@read], reads_only: true)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")

    assert has_element?(
             view,
             "#hub-row-rules-table [data-testid=hub-rule-line]",
             "Only the tools that read"
           )

    assert has_element?(view, "[data-testid=hub-row-rules-gets]")

    {:ok, built_in, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "rules")
    assert has_element?(built_in, "[data-testid=hub-row-rules]")
    refute has_element?(built_in, "[data-testid=hub-row-rule-add]")
  end

  test "a master on All sites adds a rule on a site's MCP", ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)

    master =
      MishkaCmsCore.Test.Admin.create_admin(
        "row-#{System.unique_integer([:positive])}@example.com"
      )

    conn = MishkaCmsCore.Test.Admin.log_in(MishkaCmsCore.Test.Admin.build_conn_for_host(), master)
    :ok = Rules.follow(ctx.site.id)

    {:ok, view, _html} = open_hub(conn, :mcp, mcp, tab: "rules", site: ctx.site.id)
    add(view, %{"every" => "true", "cap" => "ask"})
    assert_receive {:hub_rules, _site, :mcp}
    assert [%{"tool" => "*", "cap" => "ask"}] = rules_of(mcp, ctx.site.id)
  end

  test "a key's Rules tab adds and takes away its own rules, kept with why", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "rules")
    :ok = Rules.follow(ctx.site.id)
    assert has_element?(view, "[data-testid=hub-row-rules][data-row=key]")

    add(view, %{"tools" => [@read], "cap" => "person", "line" => "Read the workflows"})
    assert_receive {:hub_rules, _site, :key}

    assert [%{"cap" => "person", "line" => "Read the workflows", "id" => id}] =
             rules_of(ctx.key, ctx.site.id)

    render_async(view)
    assert has_element?(view, row(id) <> " [data-testid=hub-rule-line]", "Read the workflows")
    assert has_element?(view, row(id) <> " [data-testid=hub-rule-cap][data-cap=person]")

    view |> element(take_away(id)) |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "The key may read again"})
    assert_receive {:hub_rules, _site, :key}
    assert rules_of(ctx.key, ctx.site.id) == []

    view |> form(@filter) |> render_change(%{"from" => "taken_away"})
    render_async(view)

    assert has_element?(
             view,
             row(id) <> " [data-testid=hub-rule-source][data-source=taken_away]",
             "This key"
           )

    assert [%{kind: :rule_removed, reason: "The key may read again"}, %{kind: :rule_added}] =
             ToolChange
             |> Ash.Query.sort(id: :desc)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a person's rule on many tools with no line is refused under the field", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "rules")
    html = add(view, %{"every" => "true", "cap" => "person", "line" => ""})
    assert html =~ "Say what a person does"
    assert rules_of(ctx.key, ctx.site.id) == []
  end
end
