# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.AnswerShapeTest do
  @moduledoc """
  The shape of an outside service's good answers (#345): what is there, of which kind, and what a
  later answer does differently.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.AnswerShape

  doctest AnswerShape

  @day ~D[2026-12-24]

  defp shape(answers), do: Enum.reduce(answers, nil, &AnswerShape.remember(&2, &1, @day))

  defp items(items), do: %{"items" => items, "total" => length(items)}

  defp found(answers, answer) do
    %{differences: found} = answers |> shape() |> AnswerShape.differences(answer)
    Enum.map(found, &{&1.path, &1.what})
  end

  defp field(shape, path), do: Enum.find(shape["paths"], &(&1["path"] == path))

  @good [
    %{"name" => "Blue mug", "price" => 12, "note" => ""},
    %{"name" => "Tea", "price" => 4.5}
  ]

  test "one answer says each field, its kind, whether it is always there and may be empty" do
    shape = shape([items(@good)])

    assert %{"answers" => 1, "since" => "2026-12-24"} = shape

    assert %{"kinds" => ["number"], "always" => true, "empty" => false} =
             field(shape, "items[].price")

    assert %{"kinds" => ["text"], "always" => false, "empty" => true} =
             field(shape, "items[].note")

    refute JSON.encode!(shape) =~ "Blue mug"
    assert found([items(@good)], items(@good)) == []
  end

  test "each further answer widens it: a field left out, another kind, an empty value" do
    answers = [
      items(@good),
      items([%{"name" => "Tea", "price" => "4.50"}]),
      %{"items" => []},
      items([%{"name" => nil, "price" => 3}]),
      items(@good)
    ]

    shape = shape(answers)
    assert shape["answers"] == 5
    assert field(shape, "items[].price")["kinds"] == ["number", "text"]
    assert %{"empty" => true, "always" => true} = field(shape, "items[].name")
    assert %{"always" => false} = field(shape, "total")
    assert %{"empty" => true, "always" => true} = field(shape, "items")
    for answer <- answers, do: assert(found(answers, answer) == [])
  end

  test "a field that is gone, of another kind or newly empty is a difference, by its path" do
    good = [items(@good)]

    assert found(good, items([%{"name" => "Tea", "amount" => 4}])) == [
             {"items[].price", :missing}
           ]

    assert found(good, items([%{"name" => "Tea", "price" => "4"}])) == [{"items[].price", :kind}]
    assert found(good, items([%{"name" => "", "price" => 4}])) == [{"items[].name", :empty}]
    assert found(good, %{"items" => [], "total" => 0}) == [{"items", :empty}]

    assert %{differences: [%{of: {1, 3}}]} =
             good |> shape() |> AnswerShape.differences(items(@good ++ [%{"name" => "Cup"}]))
  end

  test "what holds the others is told once, and a page in place of data is another kind" do
    assert found([items(@good)], %{"total" => 2}) == [{"items", :missing}]
    assert found([items(@good)], "<html>Sign in</html>") == [{"", :kind}]
  end

  test "a new field is no fault and is named once, by what holds it" do
    answer = @good |> Enum.map(&Map.put(&1, "tax", %{"rate" => 5})) |> items()

    assert %{differences: [], new: ["items[].tax"]} =
             [items(@good)] |> shape() |> AnswerShape.differences(answer)
  end

  test "names that are data, such as days, are read as one and never missing" do
    rates = &%{"rates" => Map.new(&1, fn day -> {day, %{"usd" => 1.1}} end)}
    good = [rates.(["2026-12-23", "2026-12-24"])]

    assert field(shape(good), "rates.*.usd")["kinds"] == ["number"]
    assert found(good, rates.(["2026-12-25", "2026-12-26"])) == []
    dollar = %{"rates" => %{"2026-12-25" => %{"eur" => 1}, "2026-12-26" => %{"eur" => 1}}}
    assert found(good, dollar) == [{"rates.*.usd", :missing}]
  end

  test "a name with a dot in it is one field" do
    good = [%{"a.b" => 1, "c" => 2}]
    assert found(good, %{"c" => 2}) == [{~s("a.b"), :missing}]
  end

  test "a long answer is read to a limit" do
    wide = Map.new(1..500, &{"field_#{&1}_x", &1}) |> Map.put("name", "Wide")
    assert length(shape([wide])["paths"]) == 200
    deep = Enum.reduce(1..30, 1, fn _level, inner -> %{"a" => inner} end)
    assert length(shape([deep])["paths"]) == 9
  end
end
