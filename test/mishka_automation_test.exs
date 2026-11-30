# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationTest do
  use ExUnit.Case
  doctest MishkaAutomation

  test "greets the world" do
    assert MishkaAutomation.hello() == :world
  end
end
