# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.TransformTest do
  @moduledoc """
  "Change the data" (`data.transform`, #156): each name of its `set` is one value of its output, a
  text filled from the run or one rule (path, length, join, sort, filter, cut); a path the run does not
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

  test "a cut text keeps the whole words that fit, counted as the database counts letters" do
    cut = fn text, most ->
      Transform.made(%{set: %{"v" => %{"cut" => "t", "most" => most}}}, %{"t" => text})["v"]
    end

    assert cut.("Blue mugs", 9) == "Blue mugs"
    assert cut.("Blue mugs are back", 12) == "Blue mugs"
    assert cut.("Donaudampfschiff", 5) == "Donau"
    assert cut.("أكواب زرقاء", 8) == "أكواب"
    # A letter with its mark is two code points, and is kept whole or left out.
    assert cut.("ab" <> "e\u0301", 3) == "ab"
    assert cut.("", 5) == nil
    assert cut.(["a"], 5) == nil
    assert cut.(String.duplicate("a", 200), nil) == String.duplicate("a", 120)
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

  describe "the words of a page" do
    defp words(body, rule \\ %{}) do
      set = %{"words" => Map.put(rule, "words", "steps.fetch.output.body")}
      Transform.made(%{set: set}, %{"steps" => %{"fetch" => %{"output" => %{"body" => body}}}})
    end

    test "are its headings, paragraphs and lists, with no script, style, menu or comment" do
      page = """
      <html><head><title>Mugs</title><style>p { color: red }</style></head>
      <body><nav><a href="/">Home</a></nav><!-- a note for robots -->
      <h1>New mugs</h1><p>Blue <b>and</b> green.</p><ul><li>Dishwasher safe</li></ul>
      <script>alert("x")</script></body></html>
      """

      assert words(page) == %{"words" => "# New mugs\n\nBlue and green.\n\n- Dishwasher safe"}
    end

    test "are cut after the letters it may keep" do
      assert words("<p>abcdef</p>", %{"most" => 3}) == %{"words" => "abc"}
      long = String.duplicate("a", 30_000)
      assert String.length(words("<p>#{long}</p>")["words"]) == 20_000
    end

    test "are JSON for an answer that was decoded, and nothing for one with no words" do
      assert words(%{"a" => [1]}) == %{"words" => ~s({"a":[1]})}

      for empty <- ["", "<html><body><script>x()</script></body></html>", <<255, 254>>, nil] do
        assert words(empty) == %{}, inspect(empty)
      end
    end
  end
end
