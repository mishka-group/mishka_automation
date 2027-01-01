# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.WordsTest do
  @moduledoc "How a cost reads when some or all of its calls have no known price (`MishkaAutomation.Spend.Words`)."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Spend
  alias MishkaAutomation.Spend.Words

  doctest Words

  test "says on hover how many calls have no full price, nothing when all have one" do
    assert Words.title(0) == nil
    assert unmarked(Words.title(1)) =~ "1 call has no full cost"
    assert unmarked(Words.title(3)) =~ "3 calls have no full cost"
  end

  test "a tile in whole dollars writes a spend under a dollar as its cents, never as $0" do
    assert unmarked(Words.dollars(Decimal.new("0.004"), 0)) == "<$0.01"
    assert unmarked(Words.dollars(Decimal.new("0.5"), 0)) == "$0.50"
  end

  test "a cost is known when it has a price, even one of 0" do
    assert Spend.known(Decimal.new(0), :none) == nil
    assert Spend.known(Decimal.new(0), :partial) == nil
    assert Spend.known(Decimal.new(0), :price_list) == 0.0
    assert Spend.known(Decimal.new(0), :provider) == 0.0
    assert Spend.known(Decimal.new("0.02"), :partial) == 0.02
  end
end
