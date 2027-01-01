# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRulesLibraryTest do
  @moduledoc """
  The Library and a tool's page read the hub's rules (#193, stage 7): the tool page lists every
  rule on the tool, strictest first, with where it comes from, under the result in one sentence;
  a choice looser than the rule that caps it is disabled with the cap named and refused if sent
  anyway; the Library's row keeps one control, the lock in the choice the rule keeps; a rule added or taken away shows on both
  open pages without a reload; the same for a master on All sites.
  """
  use MishkaAutomation.Test.HubPageCase

  import Phoenix.LiveViewTest

  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.PlainWords
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, HubOperations, HubRules, HubTools}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Install.Extensions

  @update "hub_test:project:update"
  @read "hub_test:project:read"

  setup do
    on_exit(fn -> Kept.forget(nil) end)
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
  end

  defp policy_tab(conn, name) do
    {:ok, view, _html} = live(conn, Routes.tool_path(name, "policy"))
    view
  end

  test "the tool page lists its rules strictest first and holds a looser choice", ctx do
    {:ok, _rule} =
      Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :ask, line: nil})

    {:ok, _rule} = Rules.add(ctx.master, nil, %{tool: "hub_test:*", cap: :never})
    :ok = plug_in("hub:rules", HubRules)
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

  defp levels(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=tool-level] > span:last-child")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  test "the head, the levels and the result all say what the tightest rule makes of the tool",
       ctx do
    alone = ["Asks first", "Runs alone", "Runs alone", "Runs alone, reports after"]

    for conn <- [ctx.site_admin_conn, ctx.master_conn],
        {tool, label, said, levels} <- [
          {@read, "Runs alone", "calls it alone", alone},
          {@update, "Asks first", "asks first", List.duplicate("Asks first", 4)}
        ] do
      view = policy_tab(conn, tool)
      assert has_element?(view, "[data-testid=tool-state]", label)
      assert has_element?(view, "[data-testid=tool-rules]", said)
      assert levels(view) == levels
    end

    for {cap, label, said} <- [
          {:ask, "Asks first", "asks first"},
          {:person, "Only a person", "leaves it to a person"},
          {:never, "Never", "may never call it"}
        ] do
      {:ok, _rule} = Rules.add(ctx.master, nil, %{tool: @read, cap: cap})
      view = policy_tab(ctx.site_admin_conn, @read)

      assert has_element?(view, "[data-testid=tool-state]", label)
      assert has_element?(view, "[data-testid=tool-rules]", said)
      assert levels(view) == List.duplicate(label, 4)

      # What is in force is the picked one, and what a rule holds back is named as such.
      in_force = "[data-testid=tool-policy-in-force]"
      assert has_element?(view, in_force, label)
      assert view |> element(in_force) |> render() |> unmarked() =~ "Without that rule"
      refute has_element?(view, "[data-testid=tool-policy-alone][aria-pressed=true]")
      assert has_element?(view, "[data-testid=tool-policy-alone]", "Its default, not in force")

      assert has_element?(view, "[data-testid=tool-policy-#{cap}][aria-pressed=true]") ==
               (cap != :person)
    end
  end

  test "a choice made on the site that a rule holds back is told apart from what is in force",
       ctx do
    tool = MishkaAutomation.Tools.of(@update, ctx.site.id)

    {:ok, _set} =
      MishkaAutomation.Settings.StandIns.set_tool_policy(ctx.master, ctx.site.id, tool, :alone)

    view = policy_tab(ctx.site_admin_conn, @update)
    assert has_element?(view, "[data-testid=tool-policy-alone][aria-pressed=true]")
    refute has_element?(view, "[data-testid=tool-policy-in-force]")

    {:ok, _rule} = Rules.add(ctx.master, nil, %{tool: @update, cap: :ask})
    view = policy_tab(ctx.site_admin_conn, @update)
    assert has_element?(view, "[data-testid=tool-policy-ask][aria-pressed=true]")
    assert has_element?(view, "[data-testid=tool-policy-alone][aria-pressed=false][disabled]")
    assert has_element?(view, "[data-testid=tool-policy-chosen]", "not in force")
    assert view |> element("[data-testid=tool-policy-chosen]") |> render() =~ "Chosen on"
    assert has_element?(view, "[data-testid=tool-policy-in-force]", "Asks first")
  end

  test "a tool nothing takes back is asked for up to level 3 where it runs alone, and says why",
       ctx do
    {:ok, _set} =
      MishkaAutomation.Settings.StandIns.set_tool_policy(
        ctx.master,
        ctx.site.id,
        MishkaAutomation.Tools.of(@update, ctx.site.id),
        :alone
      )

    why = "Levels 2 and 3 ask before it, since no undo is declared for this tool."
    view = policy_tab(ctx.site_admin_conn, @update)

    assert levels(view) == ["Asks first", "Asks first", "Asks first", "Runs alone, reports after"]
    assert has_element?(view, "[data-testid=tool-levels]", why)
    refute has_element?(policy_tab(ctx.site_admin_conn, @read), "[data-testid=tool-levels]", why)
  end

  test "a rule for workflows only holds at the levels, and leaves the head to agents", ctx do
    {:ok, _rule} =
      Rules.add(ctx.site_admin, ctx.site.id, %{
        tool: @read,
        cap: :never,
        scope: %{via: :workflow}
      })

    view = policy_tab(ctx.site_admin_conn, @read)
    assert has_element?(view, "[data-testid=tool-state]", "Runs alone")
    assert levels(view) == List.duplicate("Never", 4)
  end

  test "a tool with more names says its choice holds for them, and shows a rule on another name",
       ctx do
    {:ok, _rule} = Rules.add(ctx.master, ctx.site.id, %{tool: "runs.start", cap: :never})
    view = policy_tab(ctx.master_conn, "automation:run:start")

    assert view |> element("[data-testid=tool-policy]") |> render() |> unmarked() =~
             "It also holds for #{PlainWords.rule("runs.start")}, #{PlainWords.rule("flow.subflow")}: other names of the same act."

    assert has_element?(view, "[data-testid=tool-rule][data-cap=never]", "runs.start")
    assert has_element?(view, "[data-testid=tool-policy-alone][disabled]")

    other = policy_tab(ctx.master_conn, @read)
    refute has_element?(other, "[data-testid=tool-policy]", "other names of the same act")
  end

  test "a tool that runs alone but for some records says which, until the site asks for all of them",
       ctx do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    tool = "hub_ledger:entry:update"
    said = "Asks first for one that is final"
    line = row(tool) <> " [data-testid=library-tool-asks-when]"

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      view = policy_tab(conn, tool)
      assert has_element?(view, "[data-testid=tool-rule][data-cap=ask]")

      for part <- ["tool-rule][data-source=plugin", "tool-rules", "tool-levels"],
          do: assert(view |> element("[data-testid=#{part}]") |> render() |> unmarked() =~ said)

      assert conn |> library(tool) |> element(line) |> render() |> unmarked() =~ said
    end

    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: tool, cap: :ask})
    refute has_element?(library(ctx.site_admin_conn, tool), line)
  end

  test "a rule added and taken away shows on an open tool page and Library", ctx do
    tool_view = policy_tab(ctx.site_admin_conn, @update)
    {:ok, library, _html} = live(ctx.site_admin_conn, Routes.library_path(q: @update))
    render_async(library)

    refute has_element?(library, "[data-testid=library-tool][data-name='#{@update}'] [data-lock]")

    never = %{tool: @update, cap: :never}
    open = [tool_view, library]
    {:ok, rule} = settled(open, fn -> Rules.add(ctx.site_admin, ctx.site.id, never) end)

    assert has_element?(tool_view, "[data-testid=tool-rule][data-cap=never]")
    assert has_element?(tool_view, "[data-testid=tool-policy-alone][disabled]")

    assert has_element?(
             library,
             "[data-testid=library-tool][data-name='#{@update}'] [role=group][data-cap=never] [data-testid=library-tool-policy-never][data-lock]"
           )

    assert has_element?(
             library,
             "[data-testid=library-tool][data-name='#{@update}'] [data-testid=library-tool-policy-alone][disabled]"
           )

    again = "Agents may update again"
    :ok = settled(open, fn -> Rules.remove(ctx.site_admin, ctx.site.id, rule.id, again) end)

    assert has_element?(tool_view, "[data-testid=tool-rules-empty]")
    refute has_element?(library, "[data-testid=library-tool][data-name='#{@update}'] [data-lock]")
  end

  test "a tool that a rule makes Never names no address of the hub on its open page", ctx do
    {:ok, view, _html} = live(ctx.site_admin_conn, Routes.tool_path(@update))
    assert has_element?(view, "[data-testid=tool-hub-group][data-key=all]")
    refute has_element?(view, "[data-testid=tool-hub-closed]")

    never = %{tool: @update, cap: :never}
    {:ok, rule} = settled(view, fn -> Rules.add(ctx.site_admin, ctx.site.id, never) end)

    assert has_element?(view, "[data-testid=tool-hub-closed]", "No agent finds or calls it here")
    refute has_element?(view, "[data-testid=tool-hub-group]")
    refute has_element?(view, "[data-testid=tool-hub-try]")
    assert has_element?(view, "[data-testid=tool-ways]", "At no address here")

    again = "Agents may update again"
    :ok = settled(view, fn -> Rules.remove(ctx.site_admin, ctx.site.id, rule.id, again) end)

    assert has_element?(view, "[data-testid=tool-hub-group][data-key=all]")
    refute has_element?(view, "[data-testid=tool-hub-closed]")
  end

  defp library(conn, name) do
    {:ok, view, _html} = live(conn, Routes.library_path(q: name))
    render_async(view)
    view
  end

  defp row(name), do: "[data-testid=library-tool][data-name='#{name}']"

  defp choice(view, name, policy) do
    [button] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(row(name) <> " [data-testid=library-tool-policy-#{policy}]")
      |> Enum.to_list()

    button
  end

  # The words of an attribute, without the marks that keep a name's direction.
  defp attr(node, name) do
    case LazyHTML.attribute(node, name) do
      [value] -> String.replace(value, ["\u2068", "\u2069"], "")
      [] -> nil
    end
  end

  for {who, conn} <- [site_admin: :site_admin_conn, master: :master_conn] do
    test "a held tool is one control with the lock in the choice the rule keeps (#{who})", ctx do
      {:ok, _set} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(
          ctx.master,
          ctx.site.id,
          MishkaAutomation.Tools.of(@update),
          :alone
        )

      {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :ask})
      view = library(ctx[unquote(conn)], @update)
      html = view |> render() |> LazyHTML.from_fragment()

      assert html |> LazyHTML.query(row(@update) <> " [role=group]") |> Enum.count() == 1
      refute has_element?(view, "[data-testid=library-tool-cap]")

      ask = choice(view, @update, "ask")
      assert attr(ask, "aria-pressed") == "true"
      assert attr(ask, "data-lock") == ""
      assert attr(ask, "title") =~ ~s(keeps this tool at "Asks first".)
      assert ask |> LazyHTML.query("svg") |> Enum.count() == 1

      alone = choice(view, @update, "alone")
      assert attr(alone, "disabled") == ""
      assert attr(alone, "aria-disabled") == "true"
      assert attr(alone, "data-was") == ""
      assert attr(alone, "class") =~ "line-through"
      assert attr(alone, "aria-label") =~ ~s(Runs alone. The Library's choice, "Runs alone".)
      assert attr(alone, "aria-label") =~ ~s(keeps this tool at "Asks first".)

      never = choice(view, @update, "never")
      assert attr(never, "aria-disabled") == "false"
      assert attr(never, "aria-label") == nil
    end
  end

  test "a person's rule names the middle choice A person, with the lock, and holds the others",
       ctx do
    {:ok, _rule} = Rules.add(ctx.site_admin, ctx.site.id, %{tool: @update, cap: :person})
    view = library(ctx.site_admin_conn, @update)

    middle = choice(view, @update, "ask")
    assert LazyHTML.text(middle) =~ "A person"
    assert attr(middle, "data-lock") == ""
    assert attr(middle, "aria-pressed") == "true"
    assert attr(middle, "aria-label") =~ ~s(This site keeps this tool at "Only a person".)
    assert attr(choice(view, @update, "alone"), "aria-disabled") == "true"
    assert attr(choice(view, @update, "never"), "aria-disabled") == "false"

    # Its row reads "A person", so the chip "Asks first" does not list it.
    row = "[data-testid=library-tool][data-name='#{@update}']"
    render_click(view, "pol", %{"pol" => "ask"})
    refute has_element?(view, row)
    render_click(view, "pol", %{"pol" => "person"})
    assert has_element?(view, row)
  end

  test "Used by names the agents that called a tool through the hub, and opens its calls", ctx do
    client =
      Ash.Seed.seed!(MishkaAutomation.HubClient, %{
        site_id: ctx.site.id,
        kind: :agent,
        name: "Desk agent",
        group: "all",
        user_id: ctx.site_admin.id,
        sign_in: Ash.UUIDv7.generate(),
        ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    Ash.Seed.seed!(MishkaAutomation.HubCall, %{
      site_id: ctx.site.id,
      client_id: client.id,
      group: "all",
      tool: @read,
      outcome: :ok
    })

    view = library(ctx.site_admin_conn, @read)

    assert has_element?(
             view,
             row(@read) <>
               ~s( a[data-testid=library-tool-used-agents][href="#{Routes.tool_path(@read, "calls")}"]),
             "1 agent"
           )

    refute has_element?(view, row(@read) <> " [data-testid=library-tool-used-workflows]")
    refute has_element?(view, row(@read) <> " [data-testid=library-tool-unused]")
  end

  test "an unheld tool's three choices are open and a choice is still saved", ctx do
    view = library(ctx.master_conn, @read)

    for policy <- ~w(alone ask never) do
      node = choice(view, @read, policy)
      assert attr(node, "aria-disabled") == "false"
      assert attr(node, "data-lock") == nil
      assert attr(node, "title") == nil
    end

    view |> element(row(@read) <> " [data-testid=library-tool-policy-never]") |> render_click()
    render_submit(view, "question_confirm", %{})

    assert MishkaAutomation.Settings.StandIns.tool_policies(ctx.site.id)[@read] == :never
    assert has_element?(view, row(@read) <> "[data-policy=never]")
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
