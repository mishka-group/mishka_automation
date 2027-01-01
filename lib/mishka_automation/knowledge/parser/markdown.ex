# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Markdown do
  @moduledoc """
  The core parser `markdown`, the one a note's text is read with: its blocks, not its look. The
  text is read by MDEx (`MishkaAutomation.Markdown`), CommonMark with GitHub's tables, and its tree
  becomes blocks (ADR 0101):

    * a heading, `# Title` or a line with `===` under it; a first level-one heading is the title;
    * code, in a fence with its language, or indented;
    * a table; a header row with no word in it is none;
    * a list, the items of a list inside it among its own (`MishkaAutomation.Knowledge.Parser.grouped/1`);
    * front matter between two `---` lines, as code of the language `yaml`;
    * what a quote holds, as if it stood outside it;
    * every other line, a paragraph; an HTML comment that stands by itself and a dividing line are
      left out.

  A line's marks of emphasis, code, links and HTML are kept as they are typed; a link's words and
  address are both searched. Two backslashes are not: the one that keeps a line's first mark from
  being read (`\\# 1 in the list`, `1986\\. A good year`), and the one of a cell's `\\|`, also
  inside code, where a backslash before such a pipe is written twice.

  A text larger than 5 MB, or one that takes MDEx more than 5 seconds or 100 MB, is read as
  plain text (`MishkaAutomation.Knowledge.Parser.Text`), so its words are still found.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "markdown",
    label: "Markdown",
    summary: "Reads Markdown's headings, paragraphs, lists, tables and code.",
    media_types: ["text/markdown", "text/x-markdown"]

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.Knowledge.Parser.Text
  alias MishkaAutomation.Markdown

  @doc """
  Reads `binary` into blocks. The option `reader` names one of `t:MishkaAutomation.Markdown.parser/0` in place of the
  app env's.
  """
  @impl true
  def parse(binary, options) when is_binary(binary) do
    case read(binary, options[:reader] || Markdown.parser()) do
      {:ok, blocks} -> {:ok, %{title: title(blocks), language: nil, blocks: blocks}}
      {:error, _not_utf8_or_over_a_limit} -> Text.parse(binary, %{})
    end
  end

  @doc """
  What `text` says and shows: its words without their marks and without code, the addresses its
  links and pictures lead to, and the words of each picture.

      iex> MishkaAutomation.Knowledge.Parser.Markdown.inside("A [mug](/mugs), `code`. ![Blue](/blue.webp)")
      %{text: "A mug, . Blue", links: ["/mugs", "/blue.webp"], images: ["Blue"]}
  """
  @spec inside(String.t()) :: %{text: String.t(), links: [String.t()], images: [String.t()]}
  def inside(text) do
    case Markdown.parse(text) do
      {:ok, %{nodes: nodes}} ->
        {words, links, images} = Enum.reduce(nodes, {[], [], []}, &inside/2)
        %{text: written(words), links: Enum.reverse(links), images: Enum.reverse(images)}

      {:error, _not_utf8_or_over_a_limit} ->
        %{text: text, links: [], images: []}
    end
  end

  # The words, links and pictures so far, each in reverse.
  defp inside(%MDEx.Text{literal: text}, {words, links, images}),
    do: {[text | words], links, images}

  defp inside(%MDEx.Image{url: link, nodes: nodes}, {words, links, images}) do
    {own, links, images} = Enum.reduce(nodes, {[], [link | links], images}, &inside/2)
    {own ++ words, links, [written(own) | images]}
  end

  defp inside(%MDEx.Link{url: link, nodes: nodes}, {words, links, images}),
    do: Enum.reduce(nodes, {words, [link | links], images}, &inside/2)

  defp inside(%MDEx.LinkReferenceDefinition{url: link}, {words, links, images}),
    do: {words, [link | links], images}

  defp inside(%kind{nodes: nodes}, found) when kind in [MDEx.Emph, MDEx.Strong],
    do: Enum.reduce(nodes, found, &inside/2)

  # Code, HTML, the end of a line and every block part the words around them.
  defp inside(node, {words, links, images}) do
    {words, links, images} =
      node |> Map.get(:nodes, []) |> Enum.reduce({[" " | words], links, images}, &inside/2)

    {[" " | words], links, images}
  end

  defp written(words),
    do: words |> Enum.reverse() |> IO.iodata_to_binary() |> String.split() |> Enum.join(" ")

  defp read(binary, reader) do
    with {:ok, %{nodes: nodes}} <- Markdown.parse(binary, reader) do
      lines = binary |> :binary.split(["\r\n", "\n", "\r"], [:global]) |> List.to_tuple()
      {:ok, nodes |> blocks({lines, 0}, []) |> Enum.reverse() |> Parser.grouped()}
    end
  end

  defp title([
         %{type: :code, language: "yaml"},
         %{type: :heading, level: 1, text: text} | _blocks
       ]),
       do: text

  defp title([%{type: :heading, level: 1, text: text} | _blocks]), do: text
  defp title(_blocks), do: nil

  # The blocks of `nodes`, kept in reverse. `source` is the text's lines and how many quotes stand
  # around the nodes.
  defp blocks(nodes, source, blocks), do: Enum.reduce(nodes, blocks, &block(&1, source, &2))

  defp block(%MDEx.Heading{nodes: []}, _source, blocks), do: blocks

  defp block(%MDEx.Heading{level: level, nodes: [first | _rest] = nodes}, source, blocks) do
    words = typed(first.sourcepos.start, List.last(nodes).sourcepos.end, source)
    [%{type: :heading, level: level, text: words} | blocks]
  end

  defp block(%MDEx.List{nodes: items}, source, blocks) do
    Enum.reduce(items, blocks, fn item, blocks ->
      [:item_end | blocks(item.nodes, source, [:item | blocks])]
    end)
  end

  defp block(%MDEx.BlockQuote{nodes: nodes}, {lines, quotes}, blocks),
    do: blocks(nodes, {lines, quotes + 1}, blocks)

  defp block(%MDEx.Table{nodes: [header | rows]}, source, blocks) do
    header = cells(header, source)

    [
      %{
        type: :table,
        header: if(Enum.any?(header, &(&1 != "")), do: header),
        rows: Enum.map(rows, &cells(&1, source))
      }
      | blocks
    ]
  end

  defp block(%MDEx.CodeBlock{literal: code, info: info}, _source, blocks) do
    language = info |> String.split() |> List.first()
    [%{type: :code, text: String.replace_suffix(code, "\n", ""), language: language} | blocks]
  end

  defp block(%MDEx.FrontMatter{literal: text}, _source, blocks) do
    text = text |> String.trim() |> String.trim("---") |> String.trim()
    [%{type: :code, text: text, language: "yaml"} | blocks]
  end

  # What stands behind a comment on its last line is of the same block.
  defp block(%MDEx.HtmlBlock{literal: html} = node, source, blocks) do
    with {:ok, page} <- Html.fragment(html),
         [{:comment, _hidden} | _rest] <- LazyHTML.to_tree(page) do
      [%{type: :paragraph, text: LazyHTML.text(page)} | blocks]
    else
      _no_comment -> typed_block(node, source, blocks)
    end
  end

  defp block(%MDEx.ThematicBreak{}, _source, blocks), do: blocks

  defp block(node, source, blocks), do: typed_block(node, source, blocks)

  defp typed_block(%{sourcepos: %{start: from, end: to}}, source, blocks) do
    words = Regex.replace(~r/\A(\d{0,9})\\(?=[[:punct:]])/, typed(from, to, source), "\\1")
    [%{type: :paragraph, text: words} | blocks]
  end

  defp cells(%MDEx.TableRow{nodes: cells}, source) do
    Enum.map(cells, fn %{sourcepos: %{start: from, end: to}} ->
      from |> typed(to, source) |> unescaped()
    end)
  end

  # The backslashes right before an escaped pipe are escaped too: two of them are one.
  defp unescaped(cell) do
    Regex.replace(~r/(?<!\\)(\\\\)*\\\|/, cell, fn escaped, _pairs ->
      String.duplicate("\\", div(byte_size(escaped) - 2, 2)) <> "|"
    end)
  end

  # The words from one place of the text to another as they are typed, their lines made one.
  defp typed({line, from}, {line, to}, {lines, _quotes}),
    do: lines |> elem(line - 1) |> binary_part(from - 1, to - from + 1) |> String.trim()

  defp typed({first, from}, {last, to}, {lines, quotes} = source) do
    top = lines |> elem(first - 1) |> byte_size()
    between = for line <- first..(last - 1)//1, line > first, do: elem(lines, line - 1)
    bottom = lines |> elem(last - 1) |> binary_part(0, to)

    [typed({first, from}, {first, top}, source) | between ++ [bottom]]
    |> Enum.map_join(" ", &(&1 |> unquoted(quotes) |> String.trim()))
  end

  # A line of a quote without the marks of the quotes around it.
  defp unquoted(line, 0), do: line

  defp unquoted(line, quotes) do
    case String.trim_leading(line) do
      ">" <> rest -> unquoted(rest, quotes - 1)
      line -> line
    end
  end
end
