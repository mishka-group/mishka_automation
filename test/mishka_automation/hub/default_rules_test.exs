# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.DefaultRulesTest do
  @moduledoc """
  A fresh site with no rule of its own is safe (#201, ADR 0030): the classes of `Tools` decide
  what runs alone, and the hub's own `"hub:rules"` plugin (`HubDefaultRules`) prevents what it
  names, for a master and for a site admin.
  """
  # The rules are plugins on global events, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase
  use MishkaAutomation.Test.HubRuleCase

  alias MishkaAutomation.Hooks.HubDefaultRules
  alias MishkaAutomation.Hub.{Catalog, Rule, Rules}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaCmsCore.Agent.Operation

  @moduletag :capture_log

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    people = people!(["admin:dashboard:*"])

    Map.merge(people, %{
      master_hub: hub(people.master, people.site),
      admin_hub: hub(people.admin, people.site)
    })
  end

  defp hub(user, site), do: caller(user, site.id, group: "all", read_only: false)
  defp tool(name), do: Enum.find(Catalog.tools(), &(&1.name == name))

  describe "the classes" do
    test "a removal that archives is a change its unarchive takes back, any other is permanent, permanent_destroy a person's" do
      assert %{risk: :change, default: :alone} = tool("runtime:redirect:destroy")

      assert %{risk: :person, default: :never, locked?: true} =
               library("runtime:redirect:permanent_destroy")

      assert %{risk: :permanent, default: :ask} = tool("hub_test:project:destroy")
      assert %{undo: "runtime:redirect:unarchive"} = library("runtime:redirect:destroy")
    end

    test "a real delete beside an archive stays permanent: a workflow's, and its archive and its unarchive take each other back" do
      archive = "automation:workflow:archive"
      unarchive = "automation:workflow:unarchive"

      assert %{risk: :change, undo: ^unarchive, risk_class: nil} = library(archive)
      assert %{risk: :change, undo: ^archive} = library(unarchive)

      assert %{risk: :permanent, default: :ask, undo: nil, risk_class: "delete"} =
               library("automation:workflow:destroy")

      # The rules of its resource: an archive asks first, and a delete is a person's.
      assert %{rule: :ask} = tool(archive)
      assert %{rule: :ask} = tool(unarchive)
      assert %{rule: :person} = tool("automation:workflow:destroy")
    end
  end

  describe "the default rules" do
    test "every rule builds, and names a tool, a prefix or a word of a name", _ctx do
      for map <- HubDefaultRules.rules(),
          do: assert({:ok, %Rule{source: :plugin}} = Rules.built(map, :plugin))
    end

    test "secrets are never an agent's: hidden for a master and for a site admin", ctx do
      for hub <- [ctx.master_hub, ctx.admin_hub] do
        assert_capped(hub, "accounts:user:turn_off_totp", :never)
        assert_capped(hub, "runtime:site_setting:clear_secret", :never)
        refute_listed(hub, "accounts:user:turn_off_totp")
        refute_listed(hub, "runtime:site_setting:clear_secret")
      end
    end

    test "changing what a person may do asks first, and reading it does not", ctx do
      assert_capped(ctx.master_hub, "accounts:user_permission:create", :ask)
      assert_capped(ctx.master_hub, "accounts:user_permission:read", :alone)

      for hub <- [ctx.master_hub, ctx.admin_hub] do
        assert_capped(hub, "accounts:user:assign_permissions", :ask)
        assert_listed(hub, "accounts:user:assign_permissions")
      end
    end

    test "removing a user is a person's, with its line", ctx do
      for hub <- [ctx.master_hub, ctx.admin_hub] do
        assert %Rule{line: "Removing a user"} =
                 assert_capped(hub, "accounts:user:tenant_destroy", :person)
      end

      assert {:refused, {:person, sentence}} =
               call_tool(ctx.admin_hub, "accounts:user:tenant_destroy", %{"id" => ctx.admin.id})

      assert sentence =~ "Removing a user"
    end

    test "a site's rule may make a default stricter, never looser", ctx do
      {:ok, _rule} =
        Rules.add(ctx.master, ctx.site.id, %{
          tool: "accounts:user:assign_permissions",
          cap: :never
        })

      assert_capped(ctx.admin_hub, "accounts:user:assign_permissions", :never)
    end
  end

  describe "a name with a word left open" do
    test "* covers one word, and the rest when it ends the pattern" do
      {:ok, rule} = Rules.built(%{tool: "*:order:refund", cap: :person, line: "Refunds"}, :plugin)

      assert Rule.covers?(rule, "shop:order:refund", :change)
      assert Rule.covers?(rule, "pay:order:refund", :change)
      refute Rule.covers?(rule, "shop:order:refund_all", :change)
      refute Rule.covers?(rule, "shop:x:order:refund", :change)

      {:ok, prefix} = Rules.built(%{tool: "shop:*", cap: :ask}, :plugin)
      assert Rule.covers?(prefix, "shop:order:refund", :change)
      refute Rule.covers?(prefix, "shops:order", :change)
    end
  end

  defp library(name), do: Enum.find(Catalog.library(nil), &(&1.name == name))

  describe "the counts" do
    test "a tool a rule keeps for a person counts as a person's, not as Never or off", ctx do
      before = Catalog.site_rules(ctx.site.id, "all")
      assert before.person > 0

      {:ok, _rule} =
        Rules.add(ctx.master, ctx.site.id, %{tool: "hub_test:project:read", cap: :person})

      rules = Catalog.site_rules(ctx.site.id, "all")
      assert rules.person == before.person + 1
      assert rules.never == before.never
      assert rules.tools == before.tools - 1

      server =
        Enum.find(Facts.servers(Catalog.tools(), ctx.site.id), fn server ->
          server.name == tool("hub_test:project:read").source
        end)

      assert server.person >= 1
      assert server.off == 0
    end

    test "on All sites a tool the sites' rules keep for a person counts as a person's, not off",
         ctx do
      name = "hub_test:project:read"
      source = tool(name).source

      server = fn site_id ->
        Enum.find(Facts.servers(Catalog.tools(), site_id), &(&1.name == source))
      end

      before = server.(nil)

      for site <- MishkaCmsCore.Runtime.States.SiteState.get_active_sites() do
        {:ok, _rule} = Rules.add(ctx.master, site.id, %{tool: name, cap: :person})
      end

      all = server.(nil)
      assert all.tools == before.tools - 1
      assert all.person == before.person + 1
      assert all.off == before.off
      assert server.(ctx.site.id).off == 0
    end

    test "a server's tools another built-in MCP holds are named beside its count, by that MCP" do
      own =
        Enum.filter(
          Catalog.tools(),
          &(&1.source == "Mishka Automation" and
              &1.group not in ["knowledge", "content", "checks"])
        )

      mine = own |> Catalog.offered_on(nil) |> Enum.take(2)
      rest = own -- mine
      regrouped = Enum.map(mine, &%{&1 | group: "account"}) ++ rest

      [row] = Facts.servers(regrouped, nil)

      assert [%{key: "account", tools: 2, label: label}] = row.elsewhere

      assert unmarked(MishkaAutomationWeb.Hub.ServerCells.tools_title(row.tools, row.elsewhere)) ==
               "#{row.tools} tools · 2 in #{label}"

      assert [%{elsewhere: []}] = Facts.servers(rest, nil)
    end
  end
end
