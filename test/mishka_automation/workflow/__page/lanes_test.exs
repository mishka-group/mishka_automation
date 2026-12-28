# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.LanesTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.Page.Lanes

  doctest Lanes

  test "each order is read back from its words in the address and from the table's fields" do
    for by <- Lanes.orders(true), order <- [{by, :asc}, Lanes.turned({by, :asc})] do
      assert Lanes.order(Lanes.order_word(order), true) == order
      assert order |> Lanes.sort() |> Lanes.sorted_by() == order
    end
  end

  test "the archived ones are not sorted by need" do
    refute :needs in Lanes.orders(false)
    assert Lanes.order("needs", false) == {:created, :desc}
  end
end
