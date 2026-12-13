# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.GuideShopRules do
  @moduledoc """
  A `"hub:rules"` plugin written from `docs/hub-plugins.md` ("Rules for agents") alone, as an
  extension that does not depend on Automation would write it: plain maps.
  """
  use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 50}

  @impl true
  def call(%{rules: rules} = data) do
    {:reply,
     %{
       data
       | rules:
           rules ++
             [
               %{tool: "hub_test:project:update", cap: :ask},
               %{tool: "hub_test:project:create", cap: :person, line: "Add a project"},
               %{tool: "hub_test:*", cap: :read_only, scope: %{who: :site_user}}
             ]
     }}
  end
end

defmodule MishkaAutomation.Hub.HubRuleCaseTest do
  @moduledoc """
  The test kit for other developers (#193, stage 9): a rules plugin written from the guide passes
  the contract with one `use` line, the contract refuses a plugin that drops what it was handed,
  queries, or names no tool of the hub, and the helpers read what the door answers.
  """
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubRuleCase, module: MishkaAutomation.Test.GuideShopRules

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Test.HubRuleCase
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  defmodule Dropper do
    @moduledoc false
    def call(data), do: {:reply, %{data | rules: [%{tool: "*", cap: :never}]}}
  end

  defmodule Querier do
    @moduledoc false
    def call(%{rules: rules} = data) do
      _one = Application.fetch_env!(:mishka_cms_core, :repo).query!("SELECT 1")
      {:reply, %{data | rules: rules}}
    end
  end

  defmodule Stranger do
    @moduledoc false
    def call(%{rules: rules} = data),
      do: {:reply, %{data | rules: rules ++ [%{tool: "no_such:tool", cap: :never}]}}
  end

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
  end

  test "the contract refuses a plugin that drops, queries or names no tool" do
    for {module, words} <- [
          {Dropper, "dropped a rule"},
          {Querier, "queried"},
          {Stranger, "which no tool of the hub is"}
        ] do
      error = assert_raise ExUnit.AssertionError, fn -> HubRuleCase.check!(module, 20) end
      assert error.message =~ words
    end
  end

  test "the helpers read what the door answers for a caller" do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    :ok = plug_in("hub:rules", MishkaAutomation.Test.GuideShopRules)

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: site.id)

    staff = caller(admin, site.id, read_only: false, group: "all")

    assert %{source: :plugin} = assert_capped(staff, "hub_test:project:update", :ask)
    assert_capped(staff, "hub_test:project:create", :person)
    assert_listed(staff, "hub_test:project:update")
    refute_listed(staff, "hub_test:project:create")

    read_only = caller(admin, site.id, group: "all")
    refute_listed(read_only, "hub_test:project:update")
    assert_listed(read_only, "hub_test:project:read")
  end
end
