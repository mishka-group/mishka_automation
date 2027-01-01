# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.MarkdownTest do
  @moduledoc """
  The Markdown parser (`MishkaAutomation.Knowledge.Parser.Markdown`, #418): its blocks, its limits,
  and that it reads back what `MishkaAutomation.Knowledge.Capture` writes.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest MishkaAutomation.Knowledge.Parser.Markdown

  alias MishkaAutomation.Knowledge.{Capture, Parser}

  defp blocks(parser, binary) do
    {:ok, parsed} = Parser.parse(parser, binary)
    parsed
  end

  # Words with every mark a block may begin with, one line, as the parsers give a text.
  defp words do
    ~w(# ## > - -- --- + * ** *** = === ~~~ ``` ` | 1. 1986. 3\) \\ \\# \\- 1\\. [a]: [a] <b> <!-- --> </div>
       <div> & &amp; _ ___ : :--- é سلام tulip /desk C# 20%)
    |> StreamData.member_of()
    |> StreamData.list_of(min_length: 1, max_length: 5)
    |> StreamData.map(&Enum.join(&1, " "))
  end

  defp a_block do
    cell = StreamData.one_of([words(), StreamData.constant("")])

    table =
      StreamData.bind(StreamData.integer(1..3), fn width ->
        row = StreamData.list_of(cell, length: width)

        gen all(
              header <-
                StreamData.one_of([
                  StreamData.list_of(words(), length: width),
                  StreamData.constant(nil)
                ]),
              rows <- StreamData.list_of(row)
            ) do
          %{type: :table, header: header, rows: rows}
        end
      end)

    code =
      gen all(
            lines <- StreamData.list_of(words()),
            language <- StreamData.member_of([nil, "sql"])
          ) do
        %{type: :code, text: Enum.join(lines, "\n"), language: language}
      end

    heading =
      StreamData.map({StreamData.integer(1..6), words()}, fn {level, text} ->
        %{type: :heading, level: level, text: text}
      end)

    StreamData.one_of([
      heading,
      StreamData.map(words(), &%{type: :paragraph, text: &1}),
      StreamData.map(StreamData.list_of(words(), min_length: 1), &%{type: :list, items: &1}),
      table,
      code
    ])
  end

  defp merged([%{type: :list} = one, %{type: :list} = two | rest]),
    do: merged([%{type: :list, items: one.items ++ two.items} | rest])

  defp merged([block | rest]), do: [block | merged(rest)]
  defp merged([]), do: []

  test "reads headings, paragraphs, lists, a table and fenced code, the first heading the title" do
    parsed =
      blocks(Parser.Markdown, """
      # Refund policy

      Refunds take 14 days
      from the day we hear.

      ## Who signs

      1. The desk
         or its lead
      2. The owner

      | Plan | Days |
      |:---|---:|
      | Basic | 14 |
      | Pro | 30 |

      ```elixir
      Refund.days(:pro)

      # a comment, not a heading
      ```
      """)

    assert parsed.title == "Refund policy"

    assert parsed.blocks == [
             %{type: :heading, level: 1, text: "Refund policy"},
             %{type: :paragraph, text: "Refunds take 14 days from the day we hear."},
             %{type: :heading, level: 2, text: "Who signs"},
             %{type: :list, items: ["The desk or its lead", "The owner"]},
             %{type: :table, header: ["Plan", "Days"], rows: [["Basic", "14"], ["Pro", "30"]]},
             %{
               type: :code,
               text: "Refund.days(:pro)\n\n# a comment, not a heading",
               language: "elixir"
             }
           ]
  end

  test "a text with no first heading has no title, and an unclosed fence keeps its lines" do
    parsed = blocks(Parser.Markdown, "Plain words.\n\n~~~\nleft open")
    assert parsed.title == nil

    assert parsed.blocks == [
             %{type: :paragraph, text: "Plain words."},
             %{type: :code, text: "left open", language: nil}
           ]
  end

  # Each row as it is written, and its cells.
  @rows [
    {~S(| a \| b | pipes a into b |), ["a | b", "pipes a into b"]},
    {~S(| `ps \| wc` | counts |), ["`ps | wc`", "counts"]},
    {~S(first | last \|), ["first", "last |"]},
    {~S(| \| | the pipe |), ["|", "the pipe"]},
    {~S(| a \\\| b | an escaped backslash, then a pipe |),
     [~S(a \| b), "an escaped backslash, then a pipe"]},
    {~S(| C:\\| a drive |), [~S(C:\\), "a drive"]},
    {~S(| \d+ | C:\dir |), [~S(\d+), ~S(C:\dir)]},
    {"|| none before |", ["", "none before"]},
    {"| none after ||", ["none after", ""]}
  ]

  for {row, cells} <- @rows do
    test "the table row #{row} has the cells #{inspect(cells)}" do
      text = "| A | B |\n| --- | --- |\n" <> unquote(row)

      assert [%{type: :table, header: ["A", "B"], rows: [unquote(cells)]}] =
               blocks(Parser.Markdown, text).blocks
    end
  end

  test "a table written by Capture comes back with every cell whole" do
    table = %{
      type: :table,
      header: ["Command", ~S(\|)],
      rows: [
        ["a | b", "`ps aux | wc -l`"],
        [~S(a\|b), ~S(a\\|b)],
        ["ends in \\", "ends in |"],
        ["|", ""],
        ["", ~S(\d+ and C:\dir)]
      ]
    }

    assert blocks(Parser.Markdown, Capture.markdown([table])).blocks == [table]
  end

  test "a cell of several lines stays one cell of the table that Capture writes" do
    sheet = blocks(Parser.Csv, ~s(Name,Address\nMona,"Harbour 5\nDubai"\nSara,Riyadh))

    assert blocks(Parser.Markdown, Capture.markdown(sheet.blocks)).blocks == [
             %{
               type: :table,
               header: ["Name", "Address"],
               rows: [["Mona", "Harbour 5 Dubai"], ["Sara", "Riyadh"]]
             }
           ]
  end

  # A text, and the blocks CommonMark says it has.
  @commonmark [
    {"Tulips\n======\n\nIn bloom\n---", [{:heading, 1, "Tulips"}, {:heading, 2, "In bloom"}]},
    {"    mix test\n    # note", [{:code, "mix test\n# note", nil}]},
    {"> # Sale\n> - one\n> last\nlazy", [{:heading, 1, "Sale"}, {:list, ["one last lazy"]}]},
    {"> > Two\n> > deep\n> >   lines", [{:paragraph, "Two deep lines"}]},
    {"Above\n\n* * *\n\nBelow", [{:paragraph, "Above"}, {:paragraph, "Below"}]},
    {"The year was\n1986. It rained.", [{:paragraph, "The year was 1986. It rained."}]},
    {"# Learn C#\n\n## Done ##", [{:heading, 1, "Learn C#"}, {:heading, 2, "Done"}]},
    {"| a |\n| - |\n| 1 |", [{:table, ["a"], [["1"]]}]},
    {"| a | b |\n| - | - |\n| 1 |", [{:table, ["a", "b"], [["1", ""]]}]},
    {"```md\n```elixir\n```", [{:code, "```elixir", "md"}]},
    {"<!-- hidden\n\nwords -->\n\n<!-- a --> Shown", [{:paragraph, "Shown"}]},
    {"<div>\nhi **you**\n</div>", [{:paragraph, "<div> hi **you** </div>"}]},
    {"[desk]: https://example.com/desk \"Desk\"",
     [{:paragraph, "[desk]: https://example.com/desk \"Desk\""}]},
    {"An *old* `a  b` [desk](/desk)  \nline &amp; é",
     [{:paragraph, "An *old* `a  b` [desk](/desk) line &amp; é"}]},
    {"\\# 1\n\n1986\\. Good\n\nC:\\dir \\*",
     [{:paragraph, "# 1"}, {:paragraph, "1986. Good"}, {:paragraph, "C:\\dir \\*"}]},
    {"one\r\ntwo\rthree", [{:paragraph, "one two three"}]},
    {"- a\n  - b\n    - c\n\n  more\n- d\n\n      mix\n- e",
     [
       {:list, ["a", "b", "c"]},
       {:paragraph, "more"},
       {:list, ["d"]},
       {:code, "mix", nil},
       {:list, ["e"]}
     ]},
    {"- a\n\n  still a\n- b", [{:list, ["a still a", "b"]}]}
  ]

  for {text, expected} <- @commonmark do
    test "#{inspect(text)} is read as CommonMark says" do
      found =
        for block <- blocks(Parser.Markdown, unquote(text)).blocks do
          case block do
            %{type: :heading} -> {:heading, block.level, block.text}
            %{type: :code} -> {:code, block.text, block.language}
            %{type: :list} -> {:list, block.items}
            %{type: :table} -> {:table, block.header, block.rows}
            %{type: :paragraph} -> {:paragraph, block.text}
          end
        end

      assert found == unquote(Macro.escape(expected))
    end
  end

  test "front matter is code, and the title is the heading after it" do
    parsed = blocks(Parser.Markdown, "---\ntitle: x\ntags: [a]\n---\n\n# Tulips\n")
    assert parsed.title == "Tulips"

    assert [%{type: :code, language: "yaml", text: "title: x\ntags: [a]"}, %{type: :heading}] =
             parsed.blocks
  end

  test "a text over a limit of the library is read as plain text, and deep nesting is read" do
    many = String.duplicate("|a", 5_000) <> "|\n" <> String.duplicate("|-", 5_000) <> "|\n"
    wide = many <> String.duplicate("|b|\n", 5_000)
    assert [%{type: :paragraph, text: "|a|a" <> _}] = blocks(Parser.Markdown, wide).blocks

    long = "# word\n\n" <> String.duplicate("a", 5_000_000)
    assert [%{type: :paragraph, text: "# word"} | _] = blocks(Parser.Markdown, long).blocks

    assert [%{type: :paragraph, text: "a"}] =
             blocks(Parser.Markdown, String.duplicate(">", 50_000) <> " a").blocks

    for mark <- ["[", "*a **b ", "`", "- ", "<a href='", "<!--", "![", "\\"] do
      assert {:ok, _parsed} = Parser.parse(Parser.Markdown, String.duplicate(mark, 50_000))
    end
  end

  property "blocks written by Capture are read back the same" do
    check all(blocks <- StreamData.list_of(a_block(), min_length: 1, max_length: 6)) do
      blocks = Parser.blocks(blocks, Parser.Html)
      written = Capture.markdown(blocks)

      # Two lists side by side are one.
      assert merged(blocks(Parser.Markdown, written).blocks) == merged(blocks), written
    end
  end

  test "a hash with no space is a paragraph, and a list after a paragraph starts its own block" do
    assert blocks(Parser.Markdown, "#hashtag here\n- one\n- two").blocks == [
             %{type: :paragraph, text: "#hashtag here"},
             %{type: :list, items: ["one", "two"]}
           ]
  end

  test "bytes that are not UTF-8 are a sentence" do
    assert {:error, "The text is not UTF-8, so it cannot be read."} =
             Parser.parse(Parser.Markdown, <<0xFF, 0xFE>>)
  end
end
