# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.NodeTableTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Limits
  alias MishkaAutomation.Helpers.NodeTable

  doctest NodeTable

  test "a node that sees no other counts as one" do
    assert NodeTable.nodes() == 1
  end

  test "the table's owner is started once, and asked nothing once the table exists" do
    assert :ok = NodeTable.ensure(Limits, Limits)
    owner = Process.whereis(Limits)
    assert is_pid(owner)
    assert :ets.whereis(Limits) != :undefined

    assert :ok = NodeTable.ensure(Limits, Limits)
    assert Process.whereis(Limits) == owner
  end
end
