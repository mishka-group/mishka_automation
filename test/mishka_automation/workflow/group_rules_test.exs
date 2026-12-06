# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.PaidPlanLimits do
  @moduledoc false
  def call(%{groups: groups, ceilings: ceilings} = data),
    do:
      {:reply,
       %{
         data
         | groups: Map.put(groups, :max_parallel, 7),
           ceilings: Map.put(ceilings, :max_parallel, 8)
       }}
end

defmodule MishkaAutomation.Workflow.GroupRulesTest do
  # The app config and the `automation:limits` event are global.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Case, only: [plug_in: 2]

  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.{Definition, Draft, GroupRules}

  setup do
    on_exit(fn ->
      Application.delete_env(:mishka_automation, :groups)
      Application.delete_env(:mishka_automation, :ceilings)
    end)
  end

  defp draft(rules, limits \\ %{}) do
    %{
      "meta" => %{"name" => "Rules"},
      "triggers" => [%{"type" => "manual"}],
      "limits" => limits,
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => Map.put(rules, "items", "input.items")
        }
      ],
      "steps" => [
        %{
          "id" => "get",
          "group" => "each",
          "type" => "delay",
          "name" => "Get",
          "settings" => %{"seconds" => 1}
        }
      ]
    }
  end

  defp join(draft) do
    {:ok, attrs} = Draft.compile(draft)
    Enum.find(attrs["steps"], &(&1["type"] == "join"))["settings"]
  end

  describe "which level wins" do
    for {name, rules, limits, config, expected} <- [
          {"the built-in value", %{}, %{}, [], 10},
          {"the app config over the built-in", %{}, %{}, [max_parallel: 4], 4},
          {"the workflow's limit over the app", %{}, %{"max_parallel" => 3}, [max_parallel: 4],
           3},
          {"the workflow's group defaults over its limit", %{},
           %{"max_parallel" => 3, "group_defaults" => %{"max_parallel" => 2}}, [max_parallel: 4],
           2},
          {"the group's own rule over everything", %{"max_parallel" => 1},
           %{"max_parallel" => 3, "group_defaults" => %{"max_parallel" => 2}}, [max_parallel: 4],
           1}
        ] do
      test name do
        Application.put_env(:mishka_automation, :groups, unquote(config))
        draft = draft(unquote(Macro.escape(rules)), unquote(Macro.escape(limits)))
        assert join(draft)["max_parallel"] == unquote(expected)
      end
    end

    test "every rule is filled, so a published version never asks the config again" do
      assert %{"join" => "all", "on_failure" => "fail", "max_parallel" => 10, "max_items" => 1000} =
               join(draft(%{}))

      assert %{"join" => "count", "count" => 2, "on_failure" => "continue"} =
               join(draft(%{"join" => "count", "count" => 2, "on_failure" => "continue"}))
    end
  end

  test "a value above the app's ceiling is refused on its group, and a published version still builds when the ceiling is lowered" do
    assert {:error, [error]} = Draft.compile(draft(%{"max_parallel" => 60}))
    assert error.group == "each"
    assert error.message =~ "50"

    {:ok, attrs} = Draft.compile(draft(%{"max_parallel" => 40}))
    Application.put_env(:mishka_automation, :ceilings, max_parallel: 20)
    assert {:error, _} = Draft.compile(draft(%{"max_parallel" => 40}))
    assert {:ok, definition} = Definition.builder(attrs)

    assert {:ok, _again} =
             definition
             |> Definition.dump()
             |> Jason.encode!()
             |> Jason.decode!()
             |> Definition.builder()
  end

  test "an unknown join or failure rule is refused on its group" do
    assert {:error, [%{group: "each"} = error]} =
             Draft.compile(draft(%{"join" => "nobody.knows"}))

    assert error.message =~ "nobody.knows"
  end

  test "a plugin on automation:limits changes the defaults and ceilings" do
    :ok = plug_in(Defaults.event(), MishkaAutomation.Test.Hooks.PaidPlanLimits)
    assert %{groups: %{max_parallel: 7}, ceilings: %{max_parallel: 8}} = Defaults.get()
    assert join(draft(%{}))["max_parallel"] == 7
    assert {:error, [_]} = Draft.compile(draft(%{"max_parallel" => 9}))
  end

  test "resolve/3 takes the rules as a page holds them, with nothing set" do
    rules = GroupRules.resolve(%{key: "x"}, %{}, Defaults.get())
    assert rules["join"] == "all" and rules["join_options"] == %{}
  end
end
