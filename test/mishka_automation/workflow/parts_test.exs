# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.PartsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.Parts

  doctest Parts

  test "the group of a split's made steps is told from a person's, and leads back to it" do
    assert Parts.ways?(Parts.ways_key("read"))
    assert Parts.group_of(Parts.ways_key("read")) == "read"
    refute Parts.ways?("read") or Parts.ways?(nil)
  end
end
