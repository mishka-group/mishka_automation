# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ParserTest do
  @moduledoc """
  The core parsers (`MishkaAutomation.Knowledge.Parser`, #231): each one's blocks for its own
  format, and the parser a media type picks.
  """
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Knowledge.Parser

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]

  alias MishkaAutomation.Knowledge.Parser

  defp blocks(parser, binary) do
    {:ok, parsed} = Parser.parse(parser, binary)
    parsed
  end

  defp reductions(page) do
    {:reductions, before} = Process.info(self(), :reductions)
    %{blocks: blocks} = blocks(Parser.Html, page)
    {:reductions, done} = Process.info(self(), :reductions)
    {done - before, blocks}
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

    test "a list inside an item gives its items, and a dl its terms and meanings" do
      page = """
      <ul><li>Tulips<ul><li>red</li><li><p>white</p><p>big</p></li></ul></li>
      <li>Roses <pre>cut(1)</pre></li></ul>
      <dl><dt>Desk</dt><dd>Open at 9</dd></dl>
      """

      assert blocks(Parser.Html, page).blocks == [
               %{type: :list, items: ["Tulips", "red", "white big", "Roses"]},
               %{type: :code, text: "cut(1)", language: nil},
               %{type: :list, items: ["Desk", "Open at 9"]}
             ]
    end

    test "a quote's paragraphs are its own, and a row with no cell is none" do
      page =
        "<blockquote><p>One.</p><p>Two.</p></blockquote><table><tr></tr><tr><td>a</td></tr></table>"

      assert blocks(Parser.Html, page).blocks == [
               %{type: :paragraph, text: "One."},
               %{type: :paragraph, text: "Two."},
               %{type: :table, header: nil, rows: [["a"]]}
             ]
    end

    test "the words in many tags deep are read once" do
      page = String.duplicate("<b>", 20_000) <> String.duplicate("word ", 20_000)
      assert {reductions, [%{text: "word word" <> _}]} = reductions(page)
      assert reductions < 20_000_000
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

defmodule MishkaAutomation.Knowledge.ParserTest.Text do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Text,
    samples: [{"One.\n\nTwo.", [:paragraph, :paragraph]}]
end

defmodule MishkaAutomation.Knowledge.ParserTest.Markdown do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Markdown,
    samples: [{"# A\n\nB.\n\n- c", [:heading, :paragraph, :list]}]
end

defmodule MishkaAutomation.Knowledge.ParserTest.Html do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Html,
    samples: [
      {"<h1>A</h1><p>B</p><table><tr><td>c</td></tr></table>", [:heading, :paragraph, :table]}
    ]
end

defmodule MishkaAutomation.Knowledge.ParserTest.Csv do
  use MishkaAutomation.Test.KnowledgeParserCase,
    async: true,
    module: MishkaAutomation.Knowledge.Parser.Csv,
    samples: [{"a,b\n1,2", [:table]}]
end
