# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.ConditionTest do
  @moduledoc "How a condition compares two values, for the rules of an eval case as well (#330)."

  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.Condition
  alias MishkaAutomation.Triggers.OnlyWhen

  doctest Condition

  test "equal to nothing is empty, in a rule and in a start's Only when" do
    for empty <- [nil, "", []], nothing <- [nil, ""] do
      assert Condition.holds?(empty, "eq", nothing)
      refute Condition.holds?(empty, "neq", nothing)
    end

    for filled <- ["a", 0, false] do
      refute Condition.holds?(filled, "eq", "")
      assert Condition.holds?(filled, "neq", "")
    end

    assert OnlyWhen.holds?(~s(excerpt is ""), %{"excerpt" => nil})
    assert OnlyWhen.holds?(~s(excerpt is ""), %{})
    refute OnlyWhen.holds?(~s(excerpt is not ""), %{"excerpt" => ""})
    assert OnlyWhen.holds?(~s(excerpt is not ""), %{"excerpt" => "A line"})
  end
end
