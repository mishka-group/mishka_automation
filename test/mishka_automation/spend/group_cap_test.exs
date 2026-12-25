# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.GroupCapTest do
  @moduledoc """
  Which budget of the groups around a step a call would pass, and what it says. What a run does with
  them is `MishkaAutomation.Spend.GroupBudgetTest`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Spend.GroupCap

  doctest GroupCap

  defp line(group, cap, spent),
    do: %{budget: %{group: group, name: group, cap: cap}, spent: Decimal.new(spent)}

  test "a call that would pass two budgets is stopped by the least one" do
    lines = [line("inner", 1, "0.9"), line("outer", 0.6, "0.5")]

    assert GroupCap.passed(lines, Decimal.new("0.2")).group == "outer"
    assert GroupCap.passed(lines, Decimal.new("0.05")) == nil
  end

  test "a budget that is spent, and one of 0, let not even a free call through" do
    assert GroupCap.passed([line("w", 1, "1")], Decimal.new(0)).group == "w"
    assert GroupCap.passed([line("w", 0, "0")], Decimal.new(0)).group == "w"
  end

  test "a budget of the whole run says so, and no group is called that" do
    budget = %{group: "*", name: "*", cap: 0.5}
    assert GroupCap.said(budget, Decimal.new("0.10")) =~ "the budget for one run of this workflow"
    assert GroupCap.said(budget, Decimal.new("0.60")) =~ "this call could cost $0.60"
    assert GroupCap.run?("*") and not GroupCap.run?("write")
  end

  test "a call of no run, or with no budget, waits for no lock" do
    assert GroupCap.lock(nil, [%{group: "w", name: "W", cap: 1}]) == []
    assert GroupCap.lock(Ecto.UUID.generate(), nil) == []
    assert GroupCap.lock(Ecto.UUID.generate(), []) == []
  end
end
