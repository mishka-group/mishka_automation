# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.TransformTest do
  @moduledoc """
  "Change the data" (`data.transform`, #156): each name of its `set` is one value of its output, a
  text filled from the run or one rule (path, length, join, sort, filter); a path the run does not
  have is left out, never a crash.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.Transform

  @data %{
    "input" => %{
      "title" => "Spring",
      "tags" => ["b", "a", "c"],
      "posts" => [
        %{"title" => "One", "lang" => "en", "n" => 2},
        %{"title" => "Two", "lang" => "de", "n" => 1},
        %{"title" => "Three", "lang" => "en", "n" => 3}
      ]
    }
  }

  defp made(set), do: Transform.made(%{set: set}, @data)

  test "a text is filled, a lone placeholder keeps its value as it is" do
    assert made(%{"t" => "{{input.title}} sale", "tags" => "{{input.tags}}"}) == %{
             "t" => "Spring sale",
             "tags" => ["b", "a", "c"]
           }
  end

  test "each rule makes its value" do
    assert made(%{
             "renamed" => %{"path" => "input.title"},
             "count" => %{"length" => "input.posts"},
             "letters" => %{"length" => "input.title"},
             "joined" => %{"join" => "input.tags", "with" => "-"},
             "titles" => %{"join" => "input.posts", "field" => "title"},
             "sorted" => %{"sort" => "input.tags"},
             "by_n" => %{"sort" => "input.posts", "by" => "n"},
             "english" => %{"filter" => "input.posts", "where" => %{"lang" => "en"}},
             "number" => 7,
             "flag" => false
           }) == %{
             "renamed" => "Spring",
             "count" => 3,
             "letters" => 6,
             "joined" => "b-a-c",
             "titles" => "One, Two, Three",
             "sorted" => ["a", "b", "c"],
             "by_n" => Enum.sort_by(@data["input"]["posts"], & &1["n"]),
             "english" => [
               Enum.at(@data["input"]["posts"], 0),
               Enum.at(@data["input"]["posts"], 2)
             ],
             "number" => 7,
             "flag" => false
           }
  end

  test "a join with a total larger than its list ends with how many more there are" do
    data = put_in(@data, ["input", "total"], 7)
    rule = %{"join" => "input.posts", "field" => "title", "total" => "input.total"}

    assert Transform.made(%{set: %{"t" => rule}}, data) == %{"t" => "One, Two, Three, and 4 more"}

    assert Transform.made(%{set: %{"t" => rule}}, put_in(data, ["input", "total"], 3)) == %{
             "t" => "One, Two, Three"
           }

    assert made(%{"t" => rule}) == %{"t" => "One, Two, Three"}
  end

  test "a path the run does not have, or a rule it does not know, is left out" do
    assert made(%{
             "a" => "{{input.none}}",
             "b" => %{"length" => "input.none"},
             "c" => %{"join" => "input.title"},
             "d" => %{"sort" => "input.none"},
             "e" => %{"filter" => "input.title", "where" => %{"x" => 1}},
             "f" => %{"what" => "input.title"},
             "g" => %{"path" => 12}
           }) == %{}

    assert Transform.made(nil, @data) == %{}
  end

  test "it runs as a step and hands its values on" do
    assert {:ok, %{outcome: "ok", output: %{"count" => 3}}} =
             Transform.run(
               %{settings: %{set: %{"count" => %{"length" => "input.posts"}}}, input: @data},
               %{}
             )
  end
end
