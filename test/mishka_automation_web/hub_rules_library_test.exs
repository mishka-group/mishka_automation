# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRulesLibraryTest do
  @moduledoc """
  The Library and a tool's page read the hub's rules (#193, stage 7): the tool page lists every
  rule on the tool, strictest first, with where it comes from, under the result in one sentence;
  a choice looser than the rule that caps it is disabled with the cap named and refused if sent
  anyway; the Library's row shows the cap with a lock; a rule added or taken away shows on both
  open pages without a reload; the same for a master on All sites.
  """
  use MishkaAutomation.Test.HubPageCase

  import Phoenix.LiveViewTest

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubRules, HubTools}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SettingsState

  @update "hub_test:project:update"
  @read "hub_test:project:read"

  setup do
    on_exit(fn -> SettingsState.delete(nil, Kept.key()) end)
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
  end

  defp policy_tab(conn, name) do
    {:ok, view, _html} = live(conn, Routes.tool_path(name, "policy"))
    view
  end

  test "the tool page lists its rules strictest first and holds a looser choice", ctx do
    :ok = plug_in("hub:rules", HubRules)

    {:ok, _rule} =
      Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :ask, line: nil})

    {:ok, _rule} = Rules.add(ctx.master, nil, %{tool: "hub_test:*", cap: :never})
    view = policy_tab(ctx.site_admin_conn, @update)

    html = render(view)
    [never_at, ask_at] = for cap <- ~w(never ask), do: :binary.match(html, ~s(data-cap="#{cap}"))
    assert never_at < ask_at
    assert has_element?(view, "[data-testid=tool-rule][data-source=master][data-cap=never]")
    assert has_element?(view, "[data-testid=tool-rule][data-source=site][data-cap=ask]")
    assert has_element?(view, "[data-testid=tool-rules]", "may never call it")

    assert has_element?(view, "[data-testid=tool-policy-alone][disabled]")
    assert has_element?(view, "[data-testid=tool-policy-ask][disabled]")
    assert has_element?(view, "[data-testid=tool-policy-held-alone]", "All sites")
    refute has_element?(view, "[data-testid=tool-policy-never][disabled]")

    render_click(view, "policy", %{"policy" => "alone"})
    assert render(view) =~ "Its rule decides"
    assert MishkaAutomation.Settings.StandIns.own_tool_policy(ctx.site.id, @update) == nil
  end

  test "a tool with no rule says so and keeps every choice open", ctx do
    view = policy_tab(ctx.site_admin_conn, @read)

    assert has_element?(view, "[data-testid=tool-rules-empty]")
    refute has_element?(view, "[data-testid=tool-policy-alone][disabled]")
    assert has_element?(view, "[data-testid=tool-rules]", "calls it alone")
  end

  test "a rule added and taken away shows on an open tool page and Library", ctx do
    tool_view = policy_tab(ctx.site_admin_conn, @update)
    {:ok, library, _html} = live(ctx.site_admin_conn, Routes.library_path(q: @update))
    render_async(library)

    refute has_element?(
             library,
             "[data-testid=library-tool][data-name='#{@update}'] [data-testid=library-tool-cap]"
           )

    :ok = Rules.follow(ctx.site.id)
    {:ok, rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :never})
    assert_receive {:hub_rules, _site, :site}
    render_async(library)

    assert has_element?(tool_view, "[data-testid=tool-rule][data-cap=never]")
    assert has_element?(tool_view, "[data-testid=tool-policy-alone][disabled]")

    assert has_element?(
             library,
             "[data-testid=library-tool][data-name='#{@update}'] [data-testid=library-tool-cap][data-cap=never]"
           )

    assert has_element?(
             library,
             "[data-testid=library-tool][data-name='#{@update}'] [data-testid=library-tool-policy-alone][disabled]"
           )

    :ok = Rules.remove(ctx.site_admin, ctx.site.id, rule.id, "Agents may update again")
    assert_receive {:hub_rules, _site, :site}
    render_async(library)

    assert has_element?(tool_view, "[data-testid=tool-rules-empty]")
    refute has_element?(library, "[data-testid=library-tool-cap]")
  end

  test "a master on All sites sees the master's rules on a tool page" do
    master =
      MishkaCmsCore.Test.Admin.create_admin(
        "lib-#{System.unique_integer([:positive])}@example.com"
      )

    conn = MishkaCmsCore.Test.Admin.log_in(MishkaCmsCore.Test.Admin.build_conn_for_host(), master)
    {:ok, _rule} = Rules.add(master, nil, %{tool: "*", cap: :ask})

    view = policy_tab(conn, @update)
    assert has_element?(view, "[data-testid=tool-rule][data-source=master][data-cap=ask]")
    assert has_element?(view, "[data-testid=tool-policy-alone][disabled]")
  end

  describe "a master reading the rules of a picked site" do
    setup ctx do
      other =
        create_site!(
          name: "second-store",
          host: "second#{System.unique_integer([:positive])}.test"
        )

      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
      {:ok, _rule} = Rules.add(ctx.master, other.id, %{tool: @update, cap: :never})
      %{other: other}
    end

    test "a rule of another site never shows on the picked site's tool page", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      view = policy_tab(ctx.master_conn, @update)

      refute has_element?(view, "[data-testid=tool-rule][data-source=site]")
      assert has_element?(view, "[data-testid=tool-rules-empty]")
      refute has_element?(view, "[data-testid=tool-policy-alone][disabled]")
    end

    test "the rule of the picked site names the site, not This site", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.other.id)
      view = policy_tab(ctx.master_conn, @update)

      assert has_element?(
               view,
               "[data-testid=tool-rule][data-source=site][data-cap=never]",
               "second-store"
             )

      refute has_element?(view, "[data-testid=tool-rule][data-source=site]", "This site")
    end

    test "a site admin still reads This site on their own rule", ctx do
      {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :ask})
      view = policy_tab(ctx.site_admin_conn, @update)

      assert has_element?(view, "[data-testid=tool-rule][data-source=site]", "This site")
    end
  end
end
