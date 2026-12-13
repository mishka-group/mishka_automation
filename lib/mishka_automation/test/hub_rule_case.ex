# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubRuleCase do
  @moduledoc """
  The contract of a `"hub:rules"` plugin (`MishkaAutomation.Hub.Rule`, #193) as one `use` line in
  a developer's own suite:

      defmodule MyShop.HubRulesTest do
        use MishkaAutomation.Test.Case, async: false
        use MishkaAutomation.Test.HubRuleCase, module: MyShop.Hub.Rules

        setup do
          :ok = plug_in("hub:tools", MyShop.Hub.Tools)
        end
      end

  The test it adds hands the plugin's `call/1` the hub's own input and checks what it answers:

    * it answers `{:reply, %{rules: [...]}}`, and every entry builds as a rule
      (`MishkaAutomation.Hub.Rules.built/2`): a tool's name, a prefix ending in `*` or `*`, a cap
      (`:ask`, `:read_only`, `:person` or `:never`) and, for a person, the line;
    * every tool a rule names is a tool of the hub (`MishkaAutomation.Hub.Catalog.tools/0`), so
      plug in the plugins that declare them in `setup`, as above;
    * it hands back every rule it was handed (a plugin only adds; the hub keeps the settings' and
      the actions' rules out of the event, so dropping others' entries is the one way to loosen);
    * it makes no database query and answers within `within_ms` (default 20 ms): it runs on every
      catalogue read of every call.

  The same `use` imports `assert_capped/3`, `assert_listed/2` and `refute_listed/2` from
  `MishkaAutomation.Test.Hub`, so a test proves what an agent then gets in a few lines:

      test "an agent asks before it refunds", %{site: site} do
        admin = create_user_with_permissions!(["admin:dashboard:shop:order"], site_id: site.id)
        caller = caller(admin, site.id, read_only: false, group: "dev")

        assert_capped(caller, "shop.refund", :ask)
        refute_listed(caller, "shop.wipe_orders")
      end

  Without `module:` the `use` line only imports the helpers.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.get(opts, :module)
    within_ms = Keyword.get(opts, :within_ms, 20)

    contract =
      if module do
        quote do
          @hub_rules unquote(module)

          test "#{inspect(@hub_rules)} keeps the hub:rules contract" do
            MishkaAutomation.Test.HubRuleCase.check!(@hub_rules, unquote(within_ms))
          end
        end
      end

    quote do
      import MishkaAutomation.Test.Hub,
        only: [assert_capped: 3, assert_listed: 2, refute_listed: 2]

      import MishkaAutomation.Test.HubLua, only: [caller: 2, caller: 3]

      unquote(contract)
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Hub.{Catalog, Rule, Rules}
  alias MishkaAutomation.Test.Case

  @handed %{"tool" => "*", "cap" => "ask", "line" => nil, "id" => "handed-by-the-hub"}

  @doc false
  def check!(module, within_ms) do
    input = %{rules: [@handed], site_id: nil}

    {{micros, answer}, queries} = Case.queries(fn -> :timer.tc(fn -> module.call(input) end) end)

    assert {:reply, %{rules: rules}} = answer,
           "#{inspect(module)} must answer {:reply, %{rules: [...]}}"

    assert is_list(rules), "#{inspect(module)} answers rules that are not a list"
    assert @handed in rules, "#{inspect(module)} dropped a rule it was handed: a plugin only adds"

    assert queries == [],
           "#{inspect(module)} queried #{inspect(queries)}: a rules plugin makes no query"

    assert micros <= within_ms * 1000,
           "#{inspect(module)} took #{div(micros, 1000)} ms, more than #{within_ms} ms"

    names = Enum.map(Catalog.tools(), & &1.name)

    for entry <- List.delete(rules, @handed) do
      assert {:ok, %Rule{} = rule} = Rules.built(entry, :plugin),
             "#{inspect(module)} answers a rule that does not build: #{inspect(entry)}"

      assert Enum.any?(names, &Rule.covers?(%{rule | risks: []}, &1, nil)),
             "#{inspect(module)} names #{rule.tool}, which no tool of the hub is"
    end

    :ok
  end
end
