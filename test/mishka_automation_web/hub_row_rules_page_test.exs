# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRowRulesPageTest do
  @moduledoc """
  The Rules tab of one MCP's page and of one key's page (#193, stage 8): each shows the row's own
  rules, Read only first; a site admin and a master add one through the Rules window and take it
  away with why; the MCP's Tools tab then shows the verdict for an agent on it; a built-in MCP is
  read only; a change shows on the open page without a reload.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.{HubClient, HubMcp}
  alias MishkaAutomation.Test.Hub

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

  defp row(id), do: "#hub-row-rules-table_hub_row_rules-#{id}"
  defp take_away(id), do: row(id) <> " [phx-value-event=hub_row_rule_ask_remove]"

  defp rules_of(%HubMcp{id: id}, site_id),
    do: Ash.get!(HubMcp, id, tenant: site_id, authorize?: false).rules

  defp rules_of(%HubClient{id: id}, site_id),
    do: Ash.get!(HubClient, id, tenant: site_id, authorize?: false).rules

  test "a site admin adds a rule on an MCP; its Tools tab shows the verdict; Take away asks why",
       ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    :ok = Rules.follow(ctx.site.id)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    assert has_element?(view, "[data-testid=hub-row-rules][data-row=mcp]")
    assert has_element?(view, "[data-testid=hub-rules-fold][data-alone]")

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

  test "an MCP's Take away says it removes the rule for good, and its tab offers no Archived",
       ctx do
    mcp = mcp!(ctx, key: "shop", name: "Shop helper", tools: [@read, @draft], reads_only: false)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "rules")
    add(view, %{"tools" => [@draft], "cap" => "never"})
    assert [%{"id" => id}] = rules_of(mcp, ctx.site.id)
    render_async(view)

    refute has_element?(view, "#hub-row-rules-table [value=taken_away]")
    view |> element(take_away(id)) |> render_click()
    assert render(view) =~ "removed for good"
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

    assert Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false).scope_why ==
             "The key may read again"
  end

  test "a person's rule on many tools with no line is refused under the field", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "rules")
    html = add(view, %{"every" => "true", "cap" => "person", "line" => ""})
    assert html =~ "Say what a person does"
    assert rules_of(ctx.key, ctx.site.id) == []
  end
end
