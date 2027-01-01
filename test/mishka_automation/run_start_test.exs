# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.RunStartTest do
  @moduledoc "What the boxes of a form that asks for a run's input stand for."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Helpers.RunStart

  @rows [
    %{name: "issue", placeholder: "value", json?: true},
    %{name: "number", placeholder: "value"},
    %{name: "note", placeholder: "value"}
  ]
  @given %{"issue" => %{"number" => 12}, "number" => 12, "note" => "Hi"}

  # What the row a person added, `name` with `text`, stands for.
  defp added(text, name \\ "added") do
    with %{"input" => %{"__extra" => %{"0" => %{"name" => ^name, "value" => value}}}} <-
           sent(%{"__extra" => %{"0" => %{"name" => name, "value" => text}}}),
         do: value
  end

  defp sent(input, more \\ %{}),
    do:
      RunStart.sent(
        %{"input" => input},
        Map.merge(%{free?: true, input_rows: @rows, input_given: @given}, more)
      )

  test "a value typed as a JSON object or list is one, in a box of its own and in an added row" do
    assert sent(%{"issue" => ~s({"number": 13}), "note" => ~s(["a", 1])}) == %{
             "input" => %{"issue" => %{"number" => 13}, "note" => ["a", 1]}
           }

    assert added(~s( {"full_name": "octo-org/site"} )) == %{"full_name" => "octo-org/site"}
  end

  test "a box opened with a number takes a number, and a text that looks like one stays text" do
    assert sent(%{"number" => "13", "note" => "13"}) == %{
             "input" => %{"number" => 13, "note" => "13"}
           }

    assert added("13") == "13"
  end

  test "what opens like JSON and is none is refused, by its name and with what is wrong" do
    assert {:halt, said} = sent(%{"issue" => ~s({"number": 13)})
    assert unmarked(said) =~ "issue is not valid JSON: it ends too early"
    assert unmarked(said) =~ ~s(Write an object as {"name": "value"} and a list as ["value"].)

    for {text, at} <- [
          {~s({"number": 13,}), "}"},
          {~s({number: 13}), "number: 13}"},
          {"{\u201Cnumber\u201D: 13}", "\u201Cnumber"},
          {~s(["a" "b"]), ~s("b"])}
        ] do
      assert {:halt, said} = added(text, "call")
      assert unmarked(said) =~ "call is not valid JSON: this cannot stand where it does: " <> at
    end
  end

  test "a text that only starts like one stays as it was typed" do
    for text <- ["[ ] Buy milk", "[1] see below", "{name} said so", "{{input.x}}"],
        do: assert(added(text) == text)

    # A box of text may hold anything.
    assert sent(%{"note" => ~s({"half")}) == %{"input" => %{"note" => ~s({"half")}}
  end

  test "with an input shape its cast reads the texts, and a box opened with an object is one again" do
    text = ~s({"number": 13})

    assert sent(%{"issue" => text, "note" => text}, %{free?: false}) == %{
             "input" => %{"issue" => %{"number" => 13}, "note" => text}
           }
  end
end
