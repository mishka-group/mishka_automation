# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.HelpersTest do
  @moduledoc """
  A search word names a run number only when a run can have it.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Run.Helpers

  doctest MishkaAutomation.Run.Helpers

  describe "run_number/1" do
    test "digits, with a # and thousands commas allowed, give the number" do
      assert Helpers.run_number("42") == 42
      assert Helpers.run_number("#42") == 42
      assert Helpers.run_number("1,042") == 1042
      assert Helpers.run_number("0") == 0
    end

    test "the largest number the column keeps is the last one a run can have" do
      assert Helpers.run_number("2147483647") == 2_147_483_647
      assert Helpers.run_number("2147483648") == nil
    end

    test "words, signs and mixed text give nil" do
      assert Helpers.run_number("digest") == nil
      assert Helpers.run_number("-1") == nil
      assert Helpers.run_number("12ab") == nil
      assert Helpers.run_number("") == nil
    end
  end
end
