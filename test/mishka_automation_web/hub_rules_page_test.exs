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
  alias MishkaAutomation.PlainWords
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

  @filter "#hub-rules-table_hub_site_rules-filter"

  defp rule_row(id), do: "#hub-rules-table_hub_site_rules-#{id}"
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
    assert render(view) =~ "It waits under Archived, where it can be restored."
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

  test "Edit changes what a site rule does, a looser change says why, and Restore returns an archived rule",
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

    view |> form(@filter) |> render_change(%{"from" => "taken_away"})
    render_async(view)

    assert has_element?(
             view,
             rule_row(id) <> " [data-testid=hub-rule-source][data-source=taken_away]"
           )

    view |> element(act(id, "hub_rule_restore")) |> render_click()
    assert render(view) =~ "The rule is back"
    assert [%{id: ^id, cap: :ask}] = Kept.own(ctx.site.id, :site)
  end

  describe "an archived rule" do
    defp archived_rows(site_id),
      do:
        Ash.read!(MishkaAutomation.HubRule,
          action: :archived,
          tenant: site_id,
          authorize?: false
        )

    defp open_archived(conn) do
      {:ok, view, _html} = open_hub(conn)
      view |> form(@filter) |> render_change(%{"from" => "taken_away"})
      render_async(view)
      view
    end

    test "sits under Archived with Restore and Delete permanently; its site admin deletes it",
         ctx do
      {:ok, rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
      :ok = Rules.remove(ctx.site_admin, ctx.site.id, rule.id, "Not needed")
      view = open_archived(ctx.site_admin_conn)

      assert render(view) =~ "Archived"
      refute render(view) =~ "Taken away"
      assert has_element?(view, act(rule.id, "hub_rule_restore"))
      assert has_element?(view, act(rule.id, "hub_rule_ask_permanent_destroy"))

      view |> element(act(rule.id, "hub_rule_ask_permanent_destroy")) |> render_click()
      assert render(view) =~ "This cannot be taken back"
      render_submit(view, "question_confirm", %{})
      assert render(view) =~ "deleted permanently"

      assert archived_rows(ctx.site.id) == []

      assert [%{tool: @update}] =
               MishkaAutomation.ToolChange
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
               |> Enum.filter(&(&1.kind == :rule_deleted))
    end

    test "a master deletes an archived rule of All sites permanently", ctx do
      master = %{ctx.master | site_id: nil}
      {:ok, rule} = Rules.add(master, nil, %{tool: @update, cap: :never})
      :ok = Rules.remove(master, nil, rule.id, "Not needed")

      :ok =
        MishkaCmsCore.Accounts.AdminSite.keep(ctx.master, MishkaCmsCore.Accounts.AdminSite.all())

      view = open_archived(ctx.master_conn)
      view |> element(act(rule.id, "hub_rule_ask_permanent_destroy")) |> render_click()
      render_submit(view, "question_confirm", %{})

      assert archived_rows(nil) |> Enum.filter(&(&1.id == rule.id)) == []
    end

    test "a live rule, or another site's, is never deleted permanently", ctx do
      {:ok, rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
      assert {:error, _live} = Rules.permanent_destroy(ctx.site_admin, ctx.site.id, rule.id)
      assert [%{id: _}] = Kept.own(ctx.site.id, :site)

      :ok = Rules.remove(ctx.site_admin, ctx.site.id, rule.id, "Not needed")
      other = MishkaCmsCore.Test.Factory.create_site!()
      elsewhere = %{ctx.site_admin | site_id: other.id}

      assert {:error, _not_theirs} = Rules.permanent_destroy(elsewhere, ctx.site.id, rule.id)
      assert {:error, _not_there} = Rules.permanent_destroy(elsewhere, other.id, rule.id)
      assert [%{id: _}] = archived_rows(ctx.site.id)
    end
  end

  test "the rules table finds a rule by its tool", ctx do
    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})

    {:ok, _rule} =
      Rules.add(ctx.site_admin, ctx.site.id, %{tool: "hub_test:project:read", cap: :ask})

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)

    view |> form(@filter) |> render_change(%{"q" => "update"})
    render_async(view)

    assert has_element?(view, "#hub-rules-table [data-testid=hub-rule-tool]", @update)

    refute has_element?(
             view,
             "#hub-rules-table [data-testid=hub-rule-tool]",
             "hub_test:project:read"
           )
  end

  test "ticking a tool with more names says the names its rule holds for too", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    view |> element("[data-testid=hub-rule-add]") |> render_click()
    render_async(view)
    refute has_element?(view, "[id^=hub-rule-form]", "other names of the same act")

    view
    |> form("[id^=hub-rule-form] form")
    |> render_change(%{"form" => %{"tools" => ["runs.start"]}})

    assert view |> element("[id^=hub-rule-form] form") |> render() |> unmarked() =~
             "It also holds for #{PlainWords.rule("automation:run:start")}, #{PlainWords.rule("flow.subflow")}: other names of the same act."
  end

  test "turning on Every tool saves nothing until Add the rule", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    view |> element("[data-testid=hub-rule-add]") |> render_click()
    render_async(view)

    view |> form("[id^=hub-rule-form] form") |> render_change(%{"form" => %{"every" => "true"}})
    render_async(view)
    assert Kept.own(ctx.site.id, :site) == []

    view
    |> form("[id^=hub-rule-form] form")
    |> render_submit(%{"form" => %{"every" => "true", "cap" => "ask"}})

    assert [%{tool: "*"}] = Kept.own(ctx.site.id, :site)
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
    site_view |> element("[data-testid=hub-rules-fold][data-kind=more]") |> render_click()
    render_async(site_view)

    assert has_element?(
             site_view,
             rule_row(id) <>
               " [data-testid=hub-rule-source][data-source=all_sites] [data-testid=hub-rule-locked]"
           )

    refute has_element?(site_view, act(id, "hub_rule_ask_remove"))
    refute has_element?(site_view, act(id, "hub_rule_edit"))

    render_async(master_view)
    assert has_element?(master_view, act(id, "hub_rule_edit"))
    refute has_element?(master_view, rule_row(id) <> " [data-testid=hub-rule-locked]")
  end

  test "the extensions' rules are folded under one row that opens and closes them, each locked",
       ctx do
    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)
    row = "#hub-rules-table [data-testid=hub-rule-tool]"
    more = "[data-testid=hub-rules-fold][data-kind=more]"

    assert has_element?(view, row, @update)
    refute has_element?(view, row, "*:*:clear_secret")
    assert has_element?(view, more)
    assert has_element?(view, more <> "[data-count]")
    assert has_element?(view, "#hub-rules-table_hub_site_rules-more [class*='span.uppercase']")

    view |> element(more) |> render_click()
    render_async(view)

    assert has_element?(view, row, "*:*:clear_secret")

    assert has_element?(
             view,
             "#hub-rules-table [data-testid=hub-rule-source][data-source=extension] [data-testid=hub-rule-locked]"
           )

    refute has_element?(view, "#hub-rules-table_hub_site_rules-more")

    view |> element("[data-testid=hub-rules-fold][data-kind=less]") |> render_click()
    render_async(view)
    refute has_element?(view, row, "*:*:clear_secret")
    assert has_element?(view, more)
  end

  test "the tabs count each place and Extensions lists only the extensions' rules", ctx do
    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    render_async(view)

    counts = MishkaAutomation.Hub.RuleRows.counts({:site, ctx.site.id}, ctx.site_admin, nil)
    assert counts["site"] == 1
    assert counts[""] == counts["site"] + counts["extension"] + counts["all_sites"]

    view |> form(@filter) |> render_change(%{"from" => "extension"})
    render_async(view)

    refute has_element?(view, "#hub-rules-table [data-testid=hub-rule-tool]", @update)

    assert has_element?(
             view,
             "#hub-rules-table [data-testid=hub-rule-source][data-source=extension]"
           )

    refute has_element?(view, "[data-testid=hub-rules-fold]")
  end

  test "a site rule looser than an extension's on every tool it covers is refused with why",
       ctx do
    :ok = plug_in("hub:rules", HubRules)

    assert {:error, error} =
             Rules.add(ctx.site_admin, ctx.site.id, %{tool: "hub_test:project:create", cap: :ask})

    assert Exception.message(error) =~ "would change nothing"

    assert {:ok, _rule} =
             Rules.add(ctx.site_admin, ctx.site.id, %{
               tool: "hub_test:project:create",
               cap: :never
             })
  end

  test "a removed server's rules leave the list and are back with a server of its prefix", ctx do
    server = fn ->
      Ash.Seed.seed!(MishkaAutomation.HubServer, %{
        site_id: ctx.site.id,
        name: "Docs",
        url: "https://docs.example.com/mcp",
        auth: "none",
        prefix: "docs",
        group: "dev",
        health: :healthy,
        tools: [%{"name" => "ask"}]
      })
    end

    listed = fn ->
      for %{mine: true, tool: tool} <-
            MishkaAutomation.Hub.RuleRows.rows({:site, ctx.site.id}, ctx.site_admin),
          do: tool
    end

    docs = server.()

    for tool <- ["outside:docs:ask", @update],
        do: {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: tool, cap: :never})

    assert Enum.sort(listed.()) == Enum.sort(["outside:docs:ask", @update])

    docs
    |> Ash.Changeset.for_update(:remove, %{why: "Gone"}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    assert listed.() == [@update]
    {rows, queries} = queries(listed)
    assert {rows, Enum.count(queries, &(&1 =~ "hub_servers"))} == {[@update], 1}

    server.()
    assert "outside:docs:ask" in listed.()
  end

  test "a site admin cannot read another site's rules through the table", ctx do
    other = MishkaCmsCore.Test.Factory.create_site!()
    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
    elsewhere = %{ctx.site_admin | site_id: other.id}

    assert [_rule | _more] =
             MishkaAutomation.Hub.RuleRows.rows({:site, ctx.site.id}, ctx.site_admin)

    assert MishkaAutomation.Hub.RuleRows.rows({:site, ctx.site.id}, elsewhere) == []
    assert MishkaAutomation.Hub.RuleRows.rows({:site, ctx.site.id}, nil) == []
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

  describe "Add a rule" do
    defp open_add(view) do
      view |> element("[data-testid=hub-rule-add]") |> render_click()
      render_async(view)
    end

    defp search_tools(view, text) do
      view |> element("[data-testid=tools-pick-search]") |> render_change(%{"tools_q" => text})
    end

    test "a new rule carries why it is there, shown in the table's Why column and kept on Edit",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_add(view)
      assert has_element?(view, "[id^=hub-rule-form] [name='form[why]']")

      view
      |> form("[id^=hub-rule-form] form")
      |> render_submit(%{
        "form" => %{"tools" => [@update], "cap" => "never", "why" => "Projects change by hand"}
      })

      assert [%{id: id, line: "Projects change by hand"}] = Kept.own(ctx.site.id, :site)
      render_async(view)

      assert has_element?(
               view,
               rule_row(id) <> " [data-testid=hub-rule-line]",
               "Projects change by hand"
             )

      assert [%{reason: "Projects change by hand"}] =
               MishkaAutomation.ToolChange
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
               |> Enum.filter(&(&1.kind == :rule_added))

      view |> element(act(id, "hub_rule_edit")) |> render_click()
      render_async(view)
      assert render(view) =~ "Projects change by hand"

      view
      |> form("[id^=hub-rule-form] form")
      |> render_submit(%{"form" => %{"cap" => "never", "why" => "Only by hand"}})

      assert [%{id: ^id, cap: :never, line: "Only by hand"}] = Kept.own(ctx.site.id, :site)
    end

    test "a tool an extension already keeps is explained in the picker, not just missing", ctx do
      :ok = plug_in("hub:rules", HubRules)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_add(view)

      html = search_tools(view, "hub_test:project:create")
      refute html =~ "No tool matches"

      held =
        "[data-testid=tools-pick-held][data-tool='hub_test:project:create'][data-cap=person]"

      assert has_element?(view, held, "for a person, so agents cannot call it already")

      refute has_element?(
               view,
               "[data-testid=tools-pick-row][data-tool='hub_test:project:create']"
             )
    end

    test "a search that names an extension's Never rule says so, even with no tool of that name",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_add(view)

      html = search_tools(view, "accounts:token")
      refute html =~ "No tool matches"

      assert has_element?(
               view,
               "[data-testid=tools-pick-held][data-tool='accounts:token:*'][data-cap=never]",
               "so a rule here would change nothing"
             )
    end

    test "a pattern typed in the picker is offered as one rule over every tool it covers", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      open_add(view)

      search_tools(view, "hub_test:project:*")

      assert has_element?(
               view,
               "[data-testid=tools-pick-pattern][data-tool='hub_test:project:*']"
             )

      assert has_element?(view, "[data-testid=tools-pick-row][data-tool='#{@update}']")

      view |> element("[data-testid=tools-pick-pattern]") |> render_click()

      view
      |> form("[id^=hub-rule-form] form")
      |> render_submit(%{"form" => %{"tools" => ["hub_test:project:*"], "cap" => "never"}})

      assert [%{tool: "hub_test:project:*", cap: :never}] = Kept.own(ctx.site.id, :site)
    end

    test "a rule that changes nothing over an extension's lock is refused with why on save",
         ctx do
      :ok = plug_in("hub:rules", HubRules)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      html = add(view, %{"tools" => ["hub_test:project:create"], "cap" => "ask"})
      assert html =~ "would change nothing"
      assert Kept.own(ctx.site.id, :site) == []
    end
  end

  test "a rule added in one open hub page shows in a second one without a reload", ctx do
    {:ok, first, _html} = open_hub(ctx.site_admin_conn)
    {:ok, second, _html} = open_hub(ctx.site_admin_conn)
    render_async(second)
    :ok = Rules.follow(ctx.site.id)

    add(first, %{"tools" => [@update], "cap" => "never"})
    assert_receive {:hub_rules, _site, :site}
    assert [%{id: id}] = Kept.own(ctx.site.id, :site)

    render_async(second)
    assert has_element?(second, rule_row(id) <> " [data-testid=hub-rule-tool]", @update)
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
