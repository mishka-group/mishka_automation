# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.NestedGroupsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.{Definition, Draft}

  defp step(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "delay",
      "name" => id,
      "settings" => %{"seconds" => 1}
    }

  defp draft(groups, steps, pipes \\ []) do
    %{
      "meta" => %{"name" => "Nested"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }
  end

  defp edges(attrs),
    do: attrs["edges"] |> Enum.map(&{&1["from"], &1["to"], &1["on"]}) |> MapSet.new()

  # "Think": together of a for-each "ask" (answer, critique) and a step "search"
  defp cluster do
    draft(
      [
        %{"key" => "think", "name" => "Think", "mode" => "together"},
        %{
          "key" => "ask",
          "name" => "Ask",
          "mode" => "for_each",
          "parent" => "think",
          "place" => 0,
          "rules" => %{"items" => "input.models"}
        }
      ],
      [step("answer", "ask"), step("critique", "ask"), step("search", "think")]
    )
  end

  test "a for-each inside a together group is one of its branches" do
    {:ok, attrs} = Draft.compile(cluster())

    assert MapSet.subset?(
             MapSet.new([
               {"think__together", "ask__each", "ok"},
               {"ask__each", "answer", "ok"},
               {"answer", "critique", "ok"},
               {"critique", "ask__join", "ok"},
               {"ask__join", "think__join", "ok"},
               {"think__together", "search", "ok"},
               {"search", "think__join", "ok"}
             ]),
             edges(attrs)
           )

    assert {:ok, _definition} = Definition.builder(attrs)
  end

  test "a together group inside an in-order group is a link of its chain, at its place" do
    attrs =
      [
        %{"key" => "main", "name" => "Main"},
        %{
          "key" => "share",
          "name" => "Share",
          "mode" => "together",
          "parent" => "main",
          "place" => 1
        }
      ]
      |> draft([
        step("first", "main"),
        step("last", "main"),
        step("a", "share"),
        step("b", "share")
      ])
      |> Draft.compile()
      |> elem(1)

    assert MapSet.subset?(
             MapSet.new([
               {"first", "share__together", "ok"},
               {"share__join", "last", "ok"}
             ]),
             edges(attrs)
           )
  end

  test "an in-order group inside a for-each runs as part of each item's chain" do
    attrs =
      [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items"}
        },
        %{"key" => "pair", "name" => "Pair", "parent" => "each"}
      ]
      |> draft([step("get", "each"), step("one", "pair"), step("two", "pair")])
      |> Draft.compile()
      |> elem(1)

    assert MapSet.subset?(
             MapSet.new([
               {"each__each", "get", "ok"},
               {"get", "one", "ok"},
               {"two", "each__join", "ok"}
             ]),
             edges(attrs)
           )
  end

  test "a parent that is missing, a cycle, too deep, and a pipe on a child each name their group or pipe" do
    missing = draft([%{"key" => "a", "name" => "A", "parent" => "nope"}], [step("s", "a")])
    assert {:error, [%{group: "a"}]} = Draft.compile(missing)

    cycle =
      draft(
        [
          %{"key" => "a", "name" => "A", "parent" => "b"},
          %{"key" => "b", "name" => "B", "parent" => "a"}
        ],
        [step("s", "a"), step("t", "b")]
      )

    assert {:error, [_ | _] = errors} = Draft.compile(cycle)
    assert Enum.all?(errors, &(is_binary(&1.group) and &1.message =~ "itself"))

    deep =
      draft(
        for {key, parent} <- [{"a", nil}, {"b", "a"}, {"c", "b"}, {"d", "c"}] do
          %{"key" => key, "name" => key, "parent" => parent}
        end,
        [step("s", "d")]
      )

    assert {:error, [%{group: "d"} = error]} = Draft.compile(deep)
    assert error.message =~ "3"

    piped =
      put_in(cluster(), ["groups"], cluster()["groups"] ++ [%{"key" => "end", "name" => "End"}])

    piped = %{
      piped
      | "steps" => piped["steps"] ++ [step("fin", "end")],
        "pipes" => [%{"from" => "ask", "to" => "end"}]
    }

    assert {:error, [%{pipe: 1}]} = Draft.compile(piped)
  end

  test "a nested draft survives a dump and builder round trip, and of/1 gives it back" do
    {:ok, definition} = Draft.definition(cluster())
    again = definition |> Definition.dump() |> Jason.encode!() |> Jason.decode!()
    assert {:ok, _} = Definition.builder(again)

    groups = Draft.of(definition)["groups"]
    assert %{"parent" => "think", "place" => 0} = Enum.find(groups, &(&1["key"] == "ask"))
  end
end
