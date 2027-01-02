# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubAllSitesTest do
  @moduledoc """
  The MCP hub for a master on All sites: its drawers and the people of an MCP are every site's, each with its
  site and a Site filter, and a try of a tool is made on the site picked in its window
  (`MishkaAutomationWeb.Control.SitePick`). A site admin has no such pick, and their try stays on their site.
  """
  use MishkaAutomation.Test.HubPageCase

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Hub.{Call, Numbers, RuleRows, Rules}
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.{HubCall, HubServer, HubSiteRule, People, Scope}
  alias MishkaAutomation.Test.{HubLua, OutsideServer, Titles}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @read "workflows.list"
  @write "runs.start"

  setup ctx do
    # The rules of every site are kept in the node's memory, past the end of a test.
    on_exit(fn -> Kept.forget(nil) end)
    other = create_site!()
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    other_admin = create_user_with_permissions!(["*"], site_id: other.id)
    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    %{other: other, other_admin: other_admin}
  end

  defp key!(ctx, actor, site, name),
    do: hub_key!(%{ctx | site: site, site_admin: actor}, name: name, group: "read")

  defp server!(actor, site, name) do
    outside = OutsideServer.start!(tools: [OutsideServer.tool("ask", read: true)])
    input = %{name: name, url: outside.url, auth: "none", prefix: "docs"}

    server =
      HubServer
      |> Ash.Changeset.for_create(:add, input, actor: actor, tenant: site.id)
      |> Ash.create!()

    MishkaAutomation.Test.Engine.drain()
    server
  end

  defp pick(view, id, site) do
    view |> with_target("#" <> id) |> render_click("relation_select", %{"id" => site.id})
    settled(view)
  end

  defp names(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
    |> Enum.sort()
  end

  defp calls_on(site_id, name \\ @read) do
    HubCall
    |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(tool == ^name)
    |> Ash.count!()
  end

  test "Try of a tool runs on the site the master picks in its window, as its admin", ctx do
    there = [actor: ctx.other_admin, tenant: ctx.other.id]
    project = Generator.generate(Generator.project(there))
    draft = Titles.draft("Digest")
    workflow = published_workflow!(%{project_id: project.id, draft: draft}, there)

    {:ok, view, _html} = open_hub(ctx.master_conn, :tool, @write)
    view |> element("[data-testid=tool-try]") |> render_click()

    assert has_element?(view, "[data-testid=tool-try-site][data-picked=false]")
    refute has_element?(view, "#tool-try-args-form")

    pick(view, "tool-try-site-pick", ctx.other)
    assert has_element?(view, "[data-testid=tool-try-site][data-picked=true]")

    view
    |> form("#tool-try-args-form",
      form: %{args: %{workflow_id: workflow.id}, key: "change"}
    )
    |> render_submit(%{form: %{run: "call"}})

    settled(view)
    assert has_element?(view, "[data-testid=tool-try-result]")
    assert {calls_on(ctx.site.id, @write), calls_on(ctx.other.id, @write)} == {0, 1}
  end

  test "Find, describe, call finds and calls on the picked site", ctx do
    {:ok, view, _html} = open_hub(ctx.master_conn, :hub, nil, try: @read)
    assert has_element?(view, "[data-testid=hub-tryout-site][data-picked=false]")
    refute has_element?(view, "[data-testid=hub-tryout-picked]")

    pick(view, "hub-tryout-site-pick", ctx.other)
    assert has_element?(view, "[data-testid=hub-tryout-picked]", @read)

    view |> element("[data-testid=hub-tryout-call]") |> render_click()
    settled(view)
    assert has_element?(view, "[data-testid=hub-tryout-result]")
    assert {calls_on(ctx.site.id), calls_on(ctx.other.id)} == {0, 1}
  end

  test "a site admin has no site to pick, and another site's id changes nothing of theirs", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :tool, @write)
    view |> element("[data-testid=tool-try]") |> render_click()
    refute has_element?(view, "[data-testid=tool-try-site]")
    assert has_element?(view, "#tool-try-args-form")

    {:ok, hub, _html} = open_hub(ctx.site_admin_conn, :hub, nil, try: @read)
    refute has_element?(hub, "#" <> "hub-tryout-site-pick")

    for page <- [view, hub] do
      send(page.pid, {:site_picked, ctx.other.id})
      assert page |> settled() |> render() =~ "Automation"
    end

    assert Scope.on_site(ctx.site_admin, ctx.other.id) == ctx.site_admin
    assert Numbers.scope(ctx.site_admin, nil) == nil

    for master <- [ctx.master], site <- [ctx.site, ctx.other] do
      assert %{site_id: site_id} = Scope.on_site(master, site.id)
      assert site_id == site.id
    end
  end

  test "the drawers list every site's servers with their site, and a picked site's alone", ctx do
    server!(ctx.site_admin, ctx.site, "Here docs")
    server!(ctx.other_admin, ctx.other, "There docs")

    {:ok, view, _html} = open_hub(ctx.master_conn)
    view |> element("[data-testid=hub-more-sign_ins]") |> render_click()
    settled(view)
    refute render(view) =~ "Pick a site first"

    assert {:ok, %{servers: [_, _], more?: false, registration: nil}} =
             Facts.ways_in(ctx.master, nil)

    assert {:ok, %{servers: [one], more?: true}} = Facts.ways_in(ctx.master, nil, most: 1)
    assert one.site == Enum.min([ctx.site.name, ctx.other.name])

    assert {:ok, %{servers: [%{name: "There docs", site: nil}]}} =
             ctx.master |> Scope.on_site(ctx.other.id) |> Facts.ways_in(ctx.other.id)

    assert {:error, _refused} = Facts.ways_in(ctx.site_admin, nil)
  end

  test "an MCP's people are those of every site, each with their site, and the picked site's",
       ctx do
    key!(ctx, ctx.site_admin, ctx.site, "here")
    key!(ctx, ctx.other_admin, ctx.other, "there")
    key!(ctx, ctx.other_admin, ctx.other, "there-too")

    {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "read", tab: "people")
    assert names(view, "hub-mcp-user-site") == Enum.sort([ctx.site.name, ctx.other.name])
    there = ~s([data-testid=hub-mcp-user][data-user="#{ctx.other_admin.id}"])
    assert has_element?(view, there <> "[data-keys=\"2\"]", People.display(ctx.other_admin))

    pick(view, "hub-mcp-users-site", ctx.other)
    assert names(view, "hub-mcp-user-site") == [ctx.other.name]

    {:ok, own, _html} = open_hub(ctx.site_admin_conn, :mcp, "read", tab: "people")
    refute has_element?(own, "#hub-mcp-users-site")
    refute has_element?(own, there)
  end

  test "the people of every site are as many queries with five sites as with two", ctx do
    key!(ctx, ctx.site_admin, ctx.site, "here")
    key!(ctx, ctx.other_admin, ctx.other, "there")
    {:ok, page} = McpPage.read(ctx.master, "read")
    read = fn -> McpPage.users_everywhere(page, ctx.master, 20) end
    {%{users: [_, _]}, two} = queries(read)

    for n <- 1..3 do
      site = create_site!()
      :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
      admin = create_user_with_permissions!(["*"], site_id: site.id)
      key!(ctx, admin, site, "more-#{n}")
    end

    {%{users: [_, _, _, _, _]}, more} = queries(read)
    assert length(more) == length(two)
  end

  test "What I get answers for a person of the site the master picks", ctx do
    key!(ctx, ctx.other_admin, ctx.other, "there")
    {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "read")
    refute has_element?(view, "[data-testid=hub-mcp-gets-person]")

    pick(view, "hub-mcp-gets-site", ctx.other)

    view
    |> element(~s([data-testid=hub-mcp-gets-person][data-user="#{ctx.other_admin.id}"]))
    |> render_click()

    settled(view)
    assert has_element?(view, "[data-testid=hub-mcp-got]")
  end

  describe "the rules of every site" do
    setup ctx do
      add = fn actor, site_id, line ->
        {:ok, rule} =
          Rules.add(actor, site_id, %{
            tool: if(site_id, do: "workflows.list", else: "runs.start"),
            cap: :person,
            line: line
          })

        rule
      end

      %{
        every: add.(ctx.master, nil, "A rule of All sites"),
        here: add.(ctx.site_admin, ctx.site.id, "A rule here"),
        there: add.(ctx.other_admin, ctx.other.id, "A rule there")
      }
    end

    defp rule_row(id), do: "#hub-rules-table_hub_site_rules-" <> id

    defp press(view, id, event),
      do: view |> element(rule_row(id) <> " [phx-value-event=#{event}]") |> render_click()

    test "stand on one table with their sites, and the picked site's rules alone", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)
      settled(view)

      for {rule, source} <- [
            {ctx.every, "All sites"},
            {ctx.here, ctx.site.name},
            {ctx.there, ctx.other.name}
          ] do
        assert has_element?(view, rule_row(rule.id) <> " [data-testid=hub-rule-source]", source)
      end

      view
      |> element("[id^=search-select-hub-rules-table][id$=-site]")
      |> render_hook("relation_select", %{
        "filter" => "site",
        "id" => ctx.other.id,
        "label" => ctx.other.name
      })

      settled(view)
      assert has_element?(view, rule_row(ctx.there.id))
      refute has_element?(view, rule_row(ctx.here.id))
    end

    test "are changed from their row on their own site, and a new one comes in live", ctx do
      {:ok, view, _html} = open_hub(ctx.master_conn)
      settled(view)

      press(view, ctx.there.id, "hub_rule_edit")
      settled(view)

      view
      |> form("[id^=hub-rule-form] form")
      |> render_submit(%{"form" => %{"cap" => "never"}})

      assert [%{cap: :never}] = Kept.own(ctx.other.id, :site)
      assert [%{cap: :person}] = Kept.own(ctx.site.id, :site)

      press(view, ctx.there.id, "hub_rule_ask_remove")
      render_submit(view, "question_confirm", %{"reason" => "Agents may again"})
      assert {Kept.own(ctx.other.id, :site), length(Kept.own(ctx.site.id, :site))} == {[], 1}

      :ok = Rules.follow(nil)
      {:ok, new} = Rules.add(ctx.other_admin, ctx.other.id, %{tool: "receipts.read", cap: :never})
      site_id = ctx.other.id
      assert_receive {:hub_rules, ^site_id, :site}
      settled(view)
      assert has_element?(view, rule_row(new.id))
    end

    test "are one query, with five sites as with two", ctx do
      {_rows, two} = queries(fn -> RuleRows.rows({:site, nil}, ctx.master) end)

      for _n <- 1..3 do
        site = create_site!()
        :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
        {:ok, _rule} = Rules.add(ctx.master, site.id, %{tool: "workflows.list", cap: :never})
      end

      {rows, five} = queries(fn -> RuleRows.rows({:site, nil}, ctx.master) end)
      assert Enum.count(rows, &(&1.from == :site)) == 5
      assert length(five) == length(two)

      assert [%{line: "A rule there"}] =
               for(%{from: :site} = row <- rows_of(ctx, "there"), do: row)
    end

    defp rows_of(ctx, q), do: RuleRows.rows({:site, nil}, ctx.master, q: q)

    test "stay out of a site admin's reach, by the table and by the event", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      settled(view)
      refute has_element?(view, rule_row(ctx.there.id))
      refute render(view) =~ ctx.other.name

      for event <- ~w(hub_rule_edit hub_rule_restore) do
        send(view.pid, {:row_action, event, %{"id" => ctx.there.id}})
        refute view |> settled() |> has_element?("[id^=hub-rule-form] form")
      end

      for event <- ~w(hub_rule_remove hub_rule_permanent_destroy) do
        render_hook(view, event, %{"id" => ctx.there.id, "reason" => "Not theirs"})
      end

      assert [%{cap: :person}] = Kept.own(ctx.other.id, :site)
      assert HubSiteRule.place(ctx.site_admin, ctx.other.id) == ctx.site.id
      assert RuleRows.rows({:site, ctx.other.id}, ctx.site_admin) == []
      assert {:error, :not_found} = RuleRows.site_of_rule(ctx.site_admin, ctx.there.id)
    end
  end

  test "every call shows with its site, and the picked site's calls alone", ctx do
    for {user, site, tool} <- [
          {ctx.site_admin, ctx.site, "tool.here"},
          {ctx.other_admin, ctx.other, "tool.there"}
        ],
        do: user |> HubLua.caller(site.id) |> Call.log(tool, :ok, %{})

    {:ok, view, _html} = open_hub(ctx.master_conn)
    settled(view)
    lines = names(view, "hub-call-line")
    assert Enum.any?(lines, &(&1 =~ "tool.here")) and Enum.any?(lines, &(&1 =~ "tool.there"))
    assert names(view, "hub-call-site") == Enum.sort([ctx.site.name, ctx.other.name])

    view
    |> element("[id^=search-select-hub-calls][id$=-site]")
    |> render_hook("relation_select", %{
      "filter" => "site",
      "id" => ctx.other.id,
      "label" => ctx.other.name
    })

    settled(view)
    assert [line] = names(view, "hub-call-line")
    assert line =~ "tool.there"

    {:ok, own, _html} = open_hub(ctx.site_admin_conn)
    settled(own)
    refute has_element?(own, "[data-testid=hub-calls-site-filter]")
    refute render(own) =~ "tool.there"
  end

  test "a pick of a site that does not exist is not taken", ctx do
    {:ok, view, _html} = open_hub(ctx.master_conn, :tool, @write)
    view |> element("[data-testid=tool-try]") |> render_click()
    pick(view, "tool-try-site-pick", %{id: Ash.UUIDv7.generate()})
    assert has_element?(view, "[data-testid=tool-try-site][data-picked=false]")
  end
end
