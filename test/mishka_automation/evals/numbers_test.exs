# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.NumbersTest do
  @moduledoc """
  The numbers of a suite (#328) held to what others published and to a second way of working them
  out: the range to Newcombe 1998 (table I, "Wilson"), the proof of a change to Fagerland, Lydersen
  and Laake 2013 and to every split of up to 60 changed examples, counted one by one here.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Evals.Numbers

  doctest Numbers

  test "the range is the published one" do
    for {passing, of, low, high} <- [
          {81, 263, 0.2553, 0.3662},
          {15, 148, 0.0624, 0.1605},
          {0, 20, 0.0, 0.1611},
          {1, 29, 0.0061, 0.1718}
        ] do
      {found_low, found_high} = Numbers.range(passing, of)
      assert_in_delta found_low, low, 0.00005
      assert_in_delta found_high, high, 0.00005
    end
  end

  test "how often luck gives a split is the published one" do
    for {broke, fixed, often} <- [{1, 7, 0.0703}, {6, 16, 0.0525}] do
      {ways, all} = Numbers.luck(broke, fixed)
      assert_in_delta ways / all, often, 0.00005
    end
  end

  test "every split of up to 60 changed examples is proven exactly when luck gives it under 1 time in 20" do
    rows = Enum.scan(1..60, [1, 1], fn _n, row -> Enum.zip_with([0 | row], row ++ [0], &+/2) end)

    for {row, changed} <- Enum.with_index([[1, 1] | rows], 1),
        changed <= 60,
        broke <- 0..changed do
      fixed = changed - broke
      far = abs(broke - fixed)
      all = Integer.pow(2, changed)

      as_uneven =
        for {ways, k} <- Enum.with_index(row), abs(changed - 2 * k) >= far, reduce: 0 do
          sum -> sum + ways
        end

      assert Numbers.luck(broke, fixed) == {as_uneven, all}
      assert Numbers.proven?(broke, fixed) == as_uneven * 20 < all
      assert Numbers.proven?(broke, fixed) == Numbers.proven?(fixed, broke)
    end
  end

  test "nothing is said of fewer than six examples, and an even split is neither" do
    for of <- 0..5, broke <- 0..of, do: assert(Numbers.compare(broke, 0, of) == :too_few)
    assert Numbers.compare(0, 0, 6) == :same
    assert Numbers.compare(3, 3, 30) == :even
    assert Numbers.compare(0, 6, 12) == :better
    assert Numbers.compare(2, 0, 6) == :looks_worse
    for few <- 0..20, do: assert(Numbers.compare(few + 1, few, 100) == :luck)
  end

  property "a range holds the share, stays between 0 and 1 and narrows with more of the same" do
    check all(of <- integer(1..2_000), passing <- integer(0..of)) do
      {low, high} = Numbers.range(passing, of)
      assert 0.0 <= low and low <= passing / of and passing / of <= high and high <= 1.0

      {closer_low, closer_high} = Numbers.range(passing * 4, of * 4)
      assert closer_high - closer_low < high - low
    end
  end

  property "one more on the heavier side never makes a proven change unproven" do
    check all(lighter <- integer(0..30), more <- integer(1..40)) do
      heavier = lighter + more

      if Numbers.proven?(heavier, lighter),
        do: assert(Numbers.proven?(heavier + 1, lighter))
    end
  end
end
