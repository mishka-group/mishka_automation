# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.OrderTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Order

  @fixture Path.expand("../../../test/fixtures/coding/orders.json", __DIR__)

  defp orders, do: @fixture |> File.read!() |> JSON.decode!()

  test "the orders both sides are tested against are read" do
    read = for given <- orders(), do: with({:ok, order} <- Order.read(given), do: order)

    assert [
             %Order{id: "order-0001", order: "stop", round: nil, why: "Mona stopped it."},
             %Order{order: "stop", round: 2},
             %Order{order: "restart", task: nil},
             %Order{order: "push", work: %{body: _body, signature: _signature}}
           ] = read
  end

  test "an order of a site that names no id is read, one that names nothing to do is not" do
    [stop, _round, _restart, push] = orders()

    assert {:ok, %Order{id: nil}} = stop |> Map.delete("id") |> Order.read()

    for wrong <- [
          Map.delete(stop, "task"),
          Map.put(stop, "order", "delete"),
          Map.put(stop, "task", "../../home"),
          Map.delete(push, "work"),
          Map.delete(push, "id"),
          Map.put(push, "work", %{"body" => "x"}),
          "stop"
        ],
        do: assert(Order.read(wrong) == :error)
  end
end
