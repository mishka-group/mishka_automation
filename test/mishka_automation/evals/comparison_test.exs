# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.ComparisonTest do
  @moduledoc """
  What became of an example between two runs (#328): only results measured in the same way are
  compared, and each other one says why it was left out.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Comparison

  doctest Comparison

  @side %{state: :pass, example_key: "e", checks_key: "c"}

  test "every pair of states of the same measure is worse, better, the same or not compared" do
    for {before, now, change} <- [
          {:pass, :pass, :same},
          {:pass, :fail, :broke},
          {:pass, :unsteady, :broke},
          {:fail, :pass, :fixed},
          {:unsteady, :pass, :fixed},
          {:fail, :unsteady, :same},
          {:unsteady, :fail, :same},
          {:pass, :no_result, :no_result},
          {:no_result, :fail, :no_result}
        ] do
      assert Comparison.change(%{@side | state: now}, %{@side | state: before}, true) == change
    end
  end

  test "another input, other checks or another number of tries is never compared" do
    worse = %{@side | state: :fail}

    assert Comparison.change(%{worse | example_key: "other"}, @side, true) == :edited
    assert Comparison.change(%{worse | checks_key: "stricter"}, @side, true) == :checks
    assert Comparison.change(worse, @side, false) == :tries
    assert Comparison.change(worse, nil, true) == :new
  end

  test "a check's version, its options and whether it must pass are part of the measure" do
    check = %{key: "shop.in_stock", version: "1", given: %{"least" => 1}, must: false}
    key = Comparison.checks_key([check])

    for changed <- [%{version: "2"}, %{given: %{"least" => 2}}, %{must: true}] do
      refute Comparison.checks_key([Map.merge(check, changed)]) == key
    end

    other = %{check | key: "shop.cheap"}
    assert Comparison.checks_key([check, other]) == Comparison.checks_key([other, check])

    # A result kept while a rule that may fail still counted is not compared with one of now.
    of_then =
      [{"shop.in_stock", "1", check.given, false}, {"shop.cheap", "1", check.given, true}]
      |> Enum.sort()
      |> Comparison.key()

    refute Comparison.checks_key([check, %{other | must: true}]) == of_then
  end
end
