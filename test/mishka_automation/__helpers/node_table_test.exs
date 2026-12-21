# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.NodeTableTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.NodeTable
  alias MishkaAutomation.Spend.InFlight

  test "the table's owner is started once, and asked nothing once the table exists" do
    assert :ok = NodeTable.ensure(InFlight, InFlight)
    owner = Process.whereis(InFlight)
    assert is_pid(owner)
    assert :ets.whereis(InFlight) != :undefined

    assert :ok = NodeTable.ensure(InFlight, InFlight)
    assert Process.whereis(InFlight) == owner
  end
end
