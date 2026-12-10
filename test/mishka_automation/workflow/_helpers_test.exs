# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.HelpersTest do
  @moduledoc """
  The problems of a workflow are collected in one shape, whichever part found them.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.Helpers

  doctest MishkaAutomation.Workflow.Helpers

  describe "error/3" do
    test "is one problem on the main validator" do
      assert Helpers.error(:steps, "No step.") ==
               {:error, [%{field: :steps, action: :main_validator, message: "No step."}]}
    end

    test "where adds what points at the part, from a keyword list or a map" do
      assert {:error, [%{trigger: 2, message: "x"}]} = Helpers.error(:triggers, "x", trigger: 2)

      assert {:error, [%{step: "a", rule: "r"}]} =
               Helpers.error(:steps, "x", %{step: "a", rule: "r"})
    end
  end

  describe "found/1" do
    test "an error result gives its problems" do
      assert Helpers.found({:error, [%{message: "x"}]}) == [%{message: "x"}]
    end

    test "anything else gives none" do
      assert Helpers.found({:ok, 1}) == []
      assert Helpers.found(nil) == []
    end
  end

  describe "checked/2" do
    test "no problems keeps what was built" do
      assert Helpers.checked([], %{a: 1}) == {:ok, %{a: 1}}
    end

    test "any problem gives the problems alone" do
      assert Helpers.checked([%{message: "x"}], %{a: 1}) == {:error, [%{message: "x"}]}
    end
  end
end
