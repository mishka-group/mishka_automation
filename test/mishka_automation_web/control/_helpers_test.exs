# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.HelpersTest do
  @moduledoc """
  The Control map draws with one decimal.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Control.Helpers

  doctest MishkaAutomationWeb.Control.Helpers

  describe "one_decimal/1" do
    test "an integer and a float both read with one decimal" do
      assert Helpers.one_decimal(12) == "12.0"
      assert Helpers.one_decimal(12.34) == "12.3"
      assert Helpers.one_decimal(0) == "0.0"
    end

    test "a negative number keeps its sign" do
      assert Helpers.one_decimal(-3.14159) == "-3.1"
    end
  end
end
