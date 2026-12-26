# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RulesTest do
  @moduledoc """
  The hub's rules (#193, stage 1): the strictest wins whatever the order, a rule never loosens, a
  plugin of `"hub:rules"` cannot loosen what the site said, and a map that does not build is
  dropped with one warning and one telemetry event.
  """
  # The rules plugins are on a global event.
  use MishkaAutomation.Test.Case, async: false
  use ExUnitProperties

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hooks.HubDefaultRules
  alias MishkaAutomation.Hub.{Caller, Rule, Rules, Tool}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubRules, HubRulesBroken, HubRulesLoosen}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation

  @rank %{alone: 0, ask: 1, person: 2, never: 3}

  defmodule RaisingRules do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 1}

    @impl true
    def call(_data), do: raise(ArgumentError, "a rules plugin's own bug")
  end

  defp tool(name, risk, default \\ :alone) do
    {:ok, tool} =
      Tool.builder(%{
        name: name,
        resource: MishkaAutomation.Project,
        action: :read,
        risk: risk,
        default: default
      })

    tool
  end

  defp set(rules, policies \\ %{}),
    do: %Rules{site_id: Ecto.UUID.generate(), rules: rules, policies: policies}

  defp rule(map) do
    {:ok, rule} = Rules.built(map, :plugin)
    rule
  end

  defp rule_gen do
    gen all(
          tool <- member_of(["*", "shop:*", "shop:order:refund", "shop:order:read", "blog:*"]),
          cap <- member_of([:ask, :read_only, :person, :never]),
          risks <- list_of(member_of(Rule.risks()), max_length: 2),
          who <- member_of([:any, :staff, :site_user]),
          via <- member_of([:any, :outside, :workflow]),
          source <- member_of([:plugin, :site, :master, :ash, :key]),
          line <- member_of([nil, "one", "two"])
        ) do
      {:ok, rule} =
        Rules.built(
          %{
            tool: tool,
            cap: cap,
            risks: Enum.uniq(risks),
            line: line,
            scope: %{who: who, via: via}
          },
          source
        )

      rule
    end
  end

  defp tool_gen do
    gen all(
          name <- member_of(["shop:order:refund", "shop:order:read", "blog:post:publish", "x.y"]),
          risk <- member_of(Rule.risks()),
          default <- member_of([:alone, :ask, :never])
        ) do
      tool(name, risk, default)
    end
  end

  describe "the strictest wins" do
    property "any order of the same rules gives the same verdict" do
      check all(rules <- list_of(rule_gen(), max_length: 8), tool <- tool_gen()) do
        verdict = Rules.verdict(set(rules), tool, nil)
        assert Rules.verdict(set(Enum.shuffle(rules)), tool, nil) == verdict
        assert Rules.verdict(set(Enum.reverse(rules)), tool, nil) == verdict
      end
    end

    property "adding a rule never makes the verdict looser" do
      check all(
              rules <- list_of(rule_gen(), max_length: 8),
              more <- rule_gen(),
              tool <- tool_gen()
            ) do
        before = Rules.verdict(set(rules), tool, nil)
        later = Rules.verdict(set(rules ++ [more]), tool, nil)
        assert @rank[later.cap] >= @rank[before.cap]
      end
    end

    property "the same rule twice changes nothing" do
      check all(rules <- list_of(rule_gen(), max_length: 8), tool <- tool_gen()) do
        assert Rules.verdict(set(rules ++ rules), tool, nil) ==
                 Rules.verdict(set(rules), tool, nil)
      end
    end

    test "nothing capped is the base: the site's choice, else the tool's default" do
      refund = tool("shop:order:refund", :change, :ask)

      assert %Rule{cap: :ask, source: :default} = Rules.verdict(set([]), refund, nil)

      assert %Rule{cap: :alone, source: :policy} =
               Rules.verdict(set([], %{"shop:order:refund" => :alone}), refund, nil)
    end

    test "read only leaves a read and makes a change never" do
      reads = rule(%{tool: "shop:*", cap: :read_only})

      assert %Rule{cap: :alone} = Rules.verdict(set([reads]), tool("shop:order:read", :read), nil)

      assert %Rule{cap: :never, source: :plugin} =
               Rules.verdict(set([reads]), tool("shop:order:refund", :change), nil)
    end

    test "of two rules equally strict, Ash is named before the site and the site before a plugin" do
      refund = tool("shop:order:refund", :change)
      {:ok, plugin} = Rules.built(%{tool: "shop:*", cap: :ask}, :plugin)
      {:ok, site} = Rules.built(%{tool: "shop:order:refund", cap: :ask}, :site)
      {:ok, ash} = Rules.built(%{tool: "*", cap: :ask}, :ash)

      assert %Rule{source: :site} = Rules.verdict(set([plugin, site]), refund, nil)
      assert %Rule{source: :ash} = Rules.verdict(set([plugin, site, ash]), refund, nil)
    end

    # The case the order property found: same cap, source, line and tool, another scope.
    test "two rules alike but for their scope give one verdict in either order" do
      refund = tool("shop:order:refund", :change)
      everyone = rule(%{tool: "shop:*", cap: :never, line: "two"})
      outside = rule(%{tool: "shop:*", cap: :never, line: "two", scope: %{via: :outside}})

      assert Rules.verdict(set([everyone, outside]), refund, nil) ==
               Rules.verdict(set([outside, everyone]), refund, nil)
    end

    test "a scope holds only where it says" do
      refund = tool("shop:order:refund", :change)
      other = Ecto.UUID.generate()

      for scope <- [%{site_id: other}, %{group: "shop"}, %{who: :site_user}, %{via: :workflow}] do
        assert %Rule{cap: :alone} =
                 Rules.verdict(set([rule(%{tool: "*", cap: :never, scope: scope})]), refund, nil)
      end

      assert %Rule{cap: :never} =
               Rules.verdict(
                 set([rule(%{tool: "*", cap: :never, scope: %{via: :workflow}})]),
                 refund,
                 {:workflow, %{site_id: nil}}
               )
    end

    test "box: hidden, a person's, see, change and run" do
      refund = tool("shop:order:refund", :change)
      read = tool("shop:order:read", :read)

      assert Rules.box(%Rule{tool: "*", cap: :never}, read) == :hidden
      assert Rules.box(%Rule{tool: "*", cap: :person}, refund) == :person
      assert Rules.box(%Rule{tool: "*", cap: :ask}, read) == :see
      assert Rules.box(%Rule{tool: "*", cap: :ask}, refund) == :change
    end
  end

  describe "a caller's own rules" do
    setup do
      site = create_site!()

      staff =
        create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: site.id)

      buyer = create_user_with_permissions!([], site_id: site.id)
      %{site: site, staff: staff, buyer: buyer}
    end

    defp caller(user, site, attrs \\ %{}) do
      {:ok, caller} =
        %{user: user, site_id: site.id, group: "all", read_only: false}
        |> Map.merge(attrs)
        |> Caller.builder()

      caller
    end

    test "a read-only key and a person who is not staff never get a change", ctx do
      refund = tool("shop:order:refund", :change)
      set = %Rules{site_id: ctx.site.id, rules: [], policies: %{}}

      assert %Rule{cap: :alone} = Rules.verdict(set, refund, caller(ctx.staff, ctx.site))

      assert %Rule{cap: :never, source: :key} =
               Rules.verdict(set, refund, caller(ctx.staff, ctx.site, %{read_only: true}))

      assert %Rule{cap: :never, source: :hub} =
               Rules.verdict(set, refund, caller(ctx.buyer, ctx.site))
    end
  end

  describe "the plugins of hub:rules" do
    setup do
      :ok = plug_in(Operation.event(), HubOperations)
      site = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      %{site: site, admin: admin}
    end

    defp library(name), do: Enum.find(MishkaAutomation.Hub.Catalog.tools(), &(&1.name == name))

    # The rules of the plugin under test: the hub's own defaults (`HubDefaultRules`) left out.
    defp own(site_id) do
      defaults = MapSet.new(HubDefaultRules.rules(), & &1.tool)
      Enum.reject(Rules.of(site_id).rules, &MapSet.member?(defaults, &1.tool))
    end

    test "a plugin's maps become rules of the source :plugin", ctx do
      :ok = plug_in("hub:rules", HubRules)

      rules = own(ctx.site.id)
      assert length(rules) == length(HubRules.rules())
      assert Enum.all?(rules, &(&1.source == :plugin))

      assert %Rule{cap: :person, line: "Add a project"} =
               Rules.verdict(Rules.of(ctx.site.id), library("hub_test:project:create"), nil)
    end

    test "a plugin cannot loosen: Never on the site holds whatever it says", ctx do
      {:ok, _never} =
        StandIns.set_tool_policy(
          ctx.admin,
          ctx.site.id,
          Tools.of("hub_test:project:update"),
          :never
        )

      :ok = plug_in("hub:rules", HubRules)
      :ok = plug_in("hub:rules", HubRulesLoosen)
      set = Rules.of(ctx.site.id)

      assert %Rule{cap: :never, source: :policy} =
               Rules.verdict(set, library("hub_test:project:update"), nil)

      refute Enum.any?(set.rules, &(&1.cap == :alone))
      assert Enum.all?(set.rules, &(&1.source == :plugin))
    end

    test "a map that does not build is dropped with one warning and one event each", ctx do
      ref = watch_telemetry([Rules.dropped_event(), Rules.read_event()])
      :ok = plug_in("hub:rules", HubRulesBroken)

      log =
        capture_log(fn ->
          assert [%Rule{tool: "hub_test:project:update"}] = own(ctx.site.id)
        end)

      assert log =~ "hub:rules entry was dropped"
      site_id = ctx.site.id
      count = 1 + length(HubDefaultRules.rules())

      assert_received {[:mishka_cms, :automation_hub, :rules, :read], ^ref,
                       %{count: ^count, dropped: 4}, %{site_id: ^site_id}}

      for _map <- 1..4,
          do:
            assert_received(
              {[:mishka_cms, :automation_hub, :rule, :dropped], ^ref, %{count: 1}, _meta}
            )

      refute_received {[:mishka_cms, :automation_hub, :rule, :dropped], ^ref, _, _}
    end

    test "a plugin that raises before the others makes every tool Never, naming it", ctx do
      :ok = plug_in("hub:rules", RaisingRules, %{priority: 1})
      :ok = plug_in("hub:rules", HubRules)

      {set, log} = with_log(fn -> Rules.of(ctx.site.id) end)

      assert [%Rule{tool: "*", cap: :never, source: :plugin, line: line}] = set.rules
      assert line =~ inspect(RaisingRules)
      assert log =~ inspect(RaisingRules)
      refute log =~ "a rules plugin's own bug"

      for name <- ["hub_test:project:read", "hub_test:project:create"],
          do: assert(%Rule{cap: :never} = Rules.verdict(set, library(name), nil))
    end

    test "a map that says a tool may run alone is dropped: no rule allows", ctx do
      :ok = plug_in("hub:rules", HubRulesLoosen)

      capture_log(fn ->
        assert [%Rule{cap: :ask}] = own(ctx.site.id)
      end)
    end
  end
end
