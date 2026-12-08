# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TypedTest do
  use ExUnit.Case, async: true
  alias MishkaAutomation.Plugins

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomationWeb.Builder.Guard

  describe "the forms saved as you type" do
    test "a step's setup is its settings, cast by its type's shape" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.StepSetup,
          "fetch",
          %{"settings" => %{"url" => "https://a.b", "nope" => "x"}},
          %{
            settings_module: MishkaAutomation.StepType.Http.Settings
          }
        )

      assert [%{"kind" => "set_data", "id" => "fetch", "path" => ["settings"], "value" => value}] =
               ops

      assert value["url"] == "https://a.b"
      refute Map.has_key?(value, "nope")
    end

    test "a step's guard is its timeout and its tries" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.StepGuard,
          "fetch",
          %{"timeout_seconds" => "30", "attempts" => "2"},
          %{}
        )

      assert Enum.map(ops, & &1["path"]) == [["timeout_seconds"], ["retry", "max_attempts"]]
      assert Enum.map(ops, & &1["value"]) == [30, 2]
    end

    test "a group's rules go under rules, its mode beside them, an empty one left out" do
      ops =
        Typed.ops(
          MishkaAutomation.Builder.GroupSetup,
          "write",
          %{
            "mode" => "together",
            "on_failure" => "continue",
            "join" => "",
            "max_parallel" => "5",
            "retry_times" => "1",
            "retry_then" => "ask"
          },
          %{}
        )

      paths = Map.new(ops, &{&1["path"], &1["value"]})
      assert paths[["mode"]] == "together"
      assert paths[["rules", "on_failure"]] == "continue"
      assert paths[["rules", "max_parallel"]] == 5
      assert paths[["rules", "retry", "times"]] == 1
      assert paths[["rules", "retry", "then"]] == "ask"
      refute Map.has_key?(paths, ["rules", "join"])
    end
  end

  describe "the Guard box" do
    test "a decision card is always a person, an outside action asks at levels 1 and 2" do
      assert {:person, _} = Guard.at(4, %{kind: :human, effect: :none})
      assert {:asks, _} = Guard.at(2, %{kind: :tool, effect: :outside})
      assert {:alone, _} = Guard.at(3, %{kind: :tool, effect: :outside})
      assert {:asks, _} = Guard.at(2, %{kind: :tool, effect: :permanent})
      assert {:alone, _} = Guard.at(4, %{kind: :tool, effect: :permanent})
      assert {:asks, _} = Guard.at(4, %{kind: :tool, effect: :none, risk_class: "payments"})
      assert {:asks, _} = Guard.at(1, %{kind: :tool, effect: :none})
      assert {:alone, _} = Guard.at(1, %{kind: :auto, effect: :none})
    end
  end

  describe "the words of a step's Setup" do
    test "every field of a step type with settings has the type's own words, never its key" do
      for type <- ["http", "health_check", "delay", "for_each"] do
        {:ok, module} = MishkaAutomation.plugin(:step_types, type)

        keys =
          Typed.setup_keys(%{step_type: module, settings_module: Plugins.values(module).settings})

        assert keys != []

        for key <- keys do
          raw = key[:name] |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()
          assert key[:label] == module.labels()[key[:name]], "#{type}.#{key[:name]}"
          refute key[:label] == raw and raw =~ ~r/ (ms|from)$|^Url$/, "#{type}.#{key[:name]}"
        end
      end
    end

    test "an HTTP step reads Address, not Url" do
      {:ok, module} = MishkaAutomation.plugin(:step_types, "http")

      keys =
        Typed.setup_keys(%{step_type: module, settings_module: Plugins.values(module).settings})

      assert Enum.find(keys, &(&1[:name] == :url))[:label] == "Address"
    end
  end
end
