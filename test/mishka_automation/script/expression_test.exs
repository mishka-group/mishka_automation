# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.ExpressionTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Script.Expression

  @loop ~w(round input steps trigger run)

  defp unknown(expression) do
    {:ok, found} = Expression.unknown_names(expression, @loop)
    found
  end

  test "a name its place does not hand it is found once, on the expression's own line" do
    assert [%{name: "rou", line: 2}] = unknown("round > 0 and\nrou < 3 and rou > 1")
  end

  test "the place's names and Lua's own are known" do
    assert unknown("round < 3 and math.floor(steps.a.output.n) > tonumber('1')") == []

    assert unknown("type(input) == 'table' and string.len(trigger.type) > 0 and nil == false") ==
             []
  end

  test "a name the expression binds itself, a parameter or a local inside a function, is known" do
    assert unknown("(function(x) local y = x; return y end)(round) < 3") == []
    assert [%{name: "z"}] = unknown("(function(x) return x + z end)(round) < 3")
  end

  test "one that does not parse is an error, as check/1 says" do
    assert Expression.unknown_names("round <", @loop) == :error
  end

  test "a # between two values is code that cannot run, never a crash" do
    assert Expression.check("ok >= 1 and failed == 0 # note") == {:error, :unreadable}
    assert {:error, :unreadable} = Expression.run("round # 2", round: 1)
    assert Expression.check("#steps > 0") == :ok
  end
end
