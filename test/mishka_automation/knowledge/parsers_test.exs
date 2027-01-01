# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ParsersTest do
  @moduledoc """
  The core parsers (`MishkaAutomation.Knowledge.Parser`, #231): each one's blocks for its own
  format, and the parser a media type picks.
  """
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]

  alias MishkaAutomation.Knowledge.{Capture, Parser}

  defp blocks(parser, binary) do
    {:ok, parsed} = Parser.parse(parser, binary)
    parsed
  end

  describe "markdown" do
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

  describe "html" do
    test "keeps the header of an article or of the main part, and drops the page's own" do
      site = "<header><h1>Bloom Shop</h1><p>Open today</p></header>"
      own = "<header><nav>Menu</nav><h1>Tulips</h1><p>By Sara</p></header><p>20% off</p>"

      for tag <- ["article", "main"] do
        parsed = blocks(Parser.Html, "<body>#{site}<#{tag}>#{own}</#{tag}></body>")

        assert parsed.title == "Tulips"

        assert parsed.blocks == [
                 %{type: :heading, level: 1, text: "Tulips"},
                 %{type: :paragraph, text: "By Sara"},
                 %{type: :paragraph, text: "20% off"}
               ]
      end
    end

    test "reads the page's words without its menus, scripts and styles" do
      parsed =
        blocks(Parser.Html, """
        <!doctype html>
        <html lang="ar">
          <head><title> Refunds </title><style>p { color: red }</style></head>
          <body>
            <nav><a href="/">Home</a></nav>
            <header>Shop name</header>
            <main>
              <h1>Refund policy</h1>
              <p>Refunds take <b>14</b> days.<script>track()</script></p>
              <div>Loose words <a href="/desk">at the desk</a></div>
              <ul><li>Ask the desk</li><li>Wait</li></ul>
              <table>
                <thead><tr><th>Plan</th><th>Days</th></tr></thead>
                <tbody><tr><td>Basic</td><td>14</td></tr></tbody>
              </table>
              <pre><code class="language-sql">SELECT 1;
        SELECT 2;</code></pre>
              <form><input name="q"><button>Search</button></form>
            </main>
            <footer>Copyright</footer>
          </body>
        </html>
        """)

      assert parsed.title == "Refunds"
      assert parsed.language == "ar"

      assert parsed.blocks == [
               %{type: :heading, level: 1, text: "Refund policy"},
               %{type: :paragraph, text: "Refunds take 14 days."},
               %{type: :paragraph, text: "Loose words at the desk"},
               %{type: :list, items: ["Ask the desk", "Wait"]},
               %{type: :table, header: ["Plan", "Days"], rows: [["Basic", "14"]]},
               %{type: :code, text: "SELECT 1;\nSELECT 2;", language: "sql"}
             ]

      text = inspect(parsed)
      refute text =~ "Home" or text =~ "Copyright" or text =~ "track" or text =~ "color"
    end

    test "a page with no title takes its first heading" do
      assert blocks(Parser.Html, "<h2>Only a heading</h2><p>And words.</p>").title ==
               "Only a heading"
    end
  end

  test "plain text is a paragraph between blank lines" do
    assert blocks(Parser.Text, "One\nline.\n\n\nTwo.").blocks == [
             %{type: :paragraph, text: "One line."},
             %{type: :paragraph, text: "Two."}
           ]
  end

  test "a media type picks its parser, ignoring its charset and case; one no parser names is text" do
    assert Parser.for_media_type("text/markdown; charset=utf-8") == Parser.Markdown
    assert Parser.for_media_type("TEXT/HTML") == Parser.Html
    assert Parser.for_media_type("text/csv") == Parser.Csv
    assert Parser.for_media_type("application/pdf") == Parser.Pdf
    assert Parser.for_media_type("image/png") == Parser.Text
    assert Parser.for_media_type(nil) == Parser.Text
  end

  test "a block of an unknown shape is dropped and told, a blank one is left out quietly" do
    ref = watch_telemetry([Parser.dropped_event()])

    assert Parser.blocks(
             [
               %{type: :quote, text: "x"},
               %{type: :paragraph, text: "  "},
               %{type: :paragraph, text: " kept "}
             ],
             Parser.Text
           ) == [%{type: :paragraph, text: "kept"}]

    assert_received {[:mishka_cms, :automation_knowledge, :plugin, :dropped], ^ref, %{count: 1},
                     %{module: Parser.Text, what: :block}}

    refute_received {_event, ^ref, _measurements, _metadata}
  end
end

defmodule MishkaAutomation.Knowledge.ParsersTest.Text do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Text,
    samples: [{"One.\n\nTwo.", [:paragraph, :paragraph]}]
end

defmodule MishkaAutomation.Knowledge.ParsersTest.Markdown do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Markdown,
    samples: [{"# A\n\nB.\n\n- c", [:heading, :paragraph, :list]}]
end

defmodule MishkaAutomation.Knowledge.ParsersTest.Html do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Html,
    samples: [
      {"<h1>A</h1><p>B</p><table><tr><td>c</td></tr></table>", [:heading, :paragraph, :table]}
    ]
end

defmodule MishkaAutomation.Knowledge.ParsersTest.Csv do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Csv,
    samples: [{"a,b\n1,2", [:table]}]
end
