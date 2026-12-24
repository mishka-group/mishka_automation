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

  test "a list is written a line each under its heading, and an empty one leaves no heading" do
    list = &made(%{"t" => Map.put(&1, "list", &2)})["t"]

    assert list.(%{"title" => "Tags"}, "input.tags") == "## Tags\n\n- b\n- a\n- c"
    assert list.(%{}, "input.tags") == "- b\n- a\n- c"
    assert list.(%{"title" => "Tags"}, "input.none") == nil
    assert list.(%{"title" => "Tags"}, "input.title") == nil

    assert Transform.made(%{set: %{"t" => %{"list" => "l", "title" => "L"}}}, %{"l" => []})["t"] ==
             nil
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

  test "a path may stand in braces, as a text writes it" do
    assert made(%{
             "count" => %{"length" => "{{input.posts}}"},
             "titles" => %{"join" => " {{ input.posts }} ", "field" => "title"}
           }) == %{"count" => 3, "titles" => "One, Two, Three"}
  end

  test "a list, or a map that is no rule, is a value as it is, its texts filled" do
    assert made(%{
             "pages" => ["https://example.com", "{{input.title}}", 3],
             "one" => %{"name" => "{{input.title}}", "tags" => "{{input.tags}}"}
           }) == %{
             "pages" => ["https://example.com", "Spring", 3],
             "one" => %{"name" => "Spring", "tags" => ["b", "a", "c"]}
           }
  end

  test "a rule that would make nothing is refused by the name of its value" do
    refused = fn rule ->
      {:error, sentence} = Transform.check_settings(%{set: %{"ok" => "x", "bad" => rule}})
      sentence
    end

    assert refused.(%{"path" => 12}) =~ "bad"
    assert refused.(%{"join" => "all the titles"}) =~ "takes the path of a value"
    assert refused.(%{"filter" => "input.posts"}) =~ "filter needs where"

    assert refused.(%{"filter" => "p", "where" => %{"a" => %{"op" => "like"}}}) =~
             "filter knows no"

    assert refused.(%{"links" => "input.page"}) =~ "links needs of"
    assert :ok = Transform.check_settings(%{set: %{"a" => %{"what" => "x"}, "b" => ["y"]}})
    assert :ok = Transform.check_settings(%{set: nil})
  end

  test "a path the run does not have is left out" do
    assert made(%{
             "a" => "{{input.none}}",
             "b" => %{"length" => "input.none"},
             "c" => %{"join" => "input.title"},
             "d" => %{"sort" => "input.none"},
             "e" => %{"filter" => "input.title", "where" => %{"x" => 1}},
             "g" => %{"path" => 12}
           }) == %{}

    assert Transform.made(nil, @data) == %{}
  end

  test "a join writes each item its own way, by a path of its own, or its first line only" do
    commits = [
      %{"commit" => %{"message" => "feat: a mug\n\nLong."}, "n" => 1},
      %{"commit" => %{"message" => "fix: size"}, "n" => 2}
    ]

    joined = fn rule ->
      set = %{"v" => Map.merge(%{"join" => "c", "with" => "|"}, rule)}
      Transform.made(%{set: set}, %{"c" => commits})["v"]
    end

    assert joined.(%{"field" => "commit.message", "first_line" => true}) ==
             "feat: a mug|fix: size"

    assert joined.(%{"as" => "{{n}}. {{commit.message}}", "first_line" => true}) ==
             "1. feat: a mug|2. fix: size"

    assert joined.(%{"as" => "{{gone}}"}) == "|"
  end

  test "a filter goes by a path of its own" do
    pages = [%{"output" => %{"ok" => true}, "n" => 1}, %{"output" => %{"ok" => false}, "n" => 2}]
    set = %{"bad" => %{"filter" => "p", "where" => %{"output.ok" => false}}}
    assert Transform.made(%{set: set}, %{"p" => pages}) == %{"bad" => [Enum.at(pages, 1)]}
  end

  test "a filter finds what is empty, filled or compared" do
    items = [
      %{"n" => 1, "text" => nil},
      %{"n" => 2, "text" => ""},
      %{"n" => 3, "text" => "Hello"},
      %{"n" => 4}
    ]

    kept = fn where ->
      set = %{"some" => %{"filter" => "p", "where" => where}}
      %{"some" => some} = Transform.made(%{set: set}, %{"p" => items})
      Enum.map(some, & &1["n"])
    end

    assert kept.(%{"text" => ""}) == [1, 2, 4]
    assert kept.(%{"text" => nil}) == [1, 2, 4]
    assert kept.(%{"text" => %{"op" => "empty"}}) == [1, 2, 4]
    assert kept.(%{"text" => %{"op" => "not_empty"}}) == [3]
    assert kept.(%{"n" => %{"op" => "gt", "value" => 2}, "text" => ""}) == [4]
    assert kept.(%{"text" => %{"op" => "contains", "value" => "ell"}}) == [3]
    assert kept.(%{"text" => "hello"}) == []
  end

  test "it names the lists it filters, wherever their path stands" do
    set = %{
      "bad" => %{"filter" => "{{steps.read.output.records}}", "where" => %{"text" => ""}},
      "first" => %{"path" => "steps.read.output.records"}
    }

    assert Transform.filters(%{"set" => set}) ==
             [{"bad", "steps.read.output.records", %{"text" => ""}}]

    assert Transform.filters(%{}) == []
  end

  describe "the links of a page" do
    defp links(body, rule \\ %{}) do
      rule = Map.merge(%{"links" => "b", "of" => "https://shop.example/en/"}, rule)
      Transform.made(%{set: %{"v" => rule}}, %{"b" => body})["v"]
    end

    test "are the addresses of its own host, whole and once, the page first" do
      page = """
      <a href="/mugs">a</a> <a href="blue#top">b</a> <a href="/mugs#sizes">c</a>
      <a href="https://elsewhere.example/">d</a> <a href="mailto:a@shop.example">e</a>
      <a href="javascript:x()">f</a> <a href="ftp://shop.example/x">g</a> <a>h</a>
      <a href="http://[bad">i</a> <a href="https://shop.example">j</a>
      """

      assert links(page) == [
               "https://shop.example/en/",
               "https://shop.example/mugs",
               "https://shop.example/en/blue",
               "https://shop.example/"
             ]
    end

    test "are those a sitemap lists, at most as many as it says" do
      map =
        "<urlset>" <>
          Enum.map_join(1..60, &"<url><loc>https://shop.example/#{&1}</loc></url>") <> "</urlset>"

      assert length(links(map)) == 50

      assert links(map, %{"most" => 2}) == ["https://shop.example/en/", "https://shop.example/1"]
    end

    test "are none for an answer that is no text" do
      assert links(%{"a" => 1}) == nil
    end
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
