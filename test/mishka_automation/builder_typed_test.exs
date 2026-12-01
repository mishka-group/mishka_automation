# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TypedTest do
  use ExUnit.Case, async: true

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
            settings_module: MishkaAutomation.StepTypes.Http.Settings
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
  end

  describe "the Guard box" do
    test "a decision card is always a person, an outside action asks at levels 1 and 2" do
      assert {:person, _} = Guard.at(4, %{kind: :human, effect: :none})
      assert {:asks, _} = Guard.at(2, %{kind: :tool, effect: :outside})
      assert {:alone, _} = Guard.at(3, %{kind: :tool, effect: :outside})
      assert {:asks, _} = Guard.at(4, %{kind: :tool, effect: :permanent})
      assert {:asks, _} = Guard.at(1, %{kind: :auto, effect: :none})
    end
  end
end
