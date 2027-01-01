# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Html do
  @moduledoc """
  The core parser `html`, through `LazyHTML` (the browser engine's parser, lexbor): a page's
  headings, paragraphs, lists, tables and preformatted code, in order. What is not the page's
  words is dropped: scripts, styles, templates, forms, frames, pictures and the page's
  navigation, header, footer and side bars. A header inside `<article>` or `<main>` is the
  text's own, often with its title, so its words stay. A list inside an item gives its items to the
  same list, and the terms and meanings of a `<dl>` are items too
  (`MishkaAutomation.Knowledge.Parser.grouped/1`). The title is the page's `<title>`, else its first
  `<h1>`; the language is the `lang` of `<html>`.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "html",
    label: "HTML",
    summary: "Reads a web page's words, without its menus, scripts and styles.",
    media_types: ["text/html", "application/xhtml+xml"]

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.Parser

  @dropped ~w(script style noscript template svg canvas iframe object embed form button select
              textarea input nav header footer aside head img picture video audio map)
  @headings %{"h1" => 1, "h2" => 2, "h3" => 3, "h4" => 4, "h5" => 5, "h6" => 6}
  @paragraphs ~w(p figcaption address summary)
  @items ~w(li dt dd)
  @parts ~w(div section article main body html blockquote ul ol dl td th)

  @impl true
  def parse(binary, options) when is_binary(binary) do
    case String.valid?(binary) do
      true ->
        with {:ok, page} <- Html.document(binary, most_bytes: options[:most_bytes]),
             do: {:ok, page |> LazyHTML.to_tree() |> parsed()}

      false ->
        {:error, "The page is not UTF-8, so it cannot be read."}
    end
  end

  defp parsed(tree) do
    tree = own_headers(tree, false)
    blocks = {[], []} |> walk(tree) |> closed() |> Enum.reverse() |> Parser.grouped()
    %{title: title(tree) || first_heading(blocks), language: lang(tree), blocks: blocks}
  end

  # A header inside the page's main text is read as a plain division, and the page's own is dropped.
  defp own_headers(nodes, inside?), do: Enum.map(nodes, &own_header(&1, inside?))

  defp own_header({"header", attrs, children}, true),
    do: {"div", attrs, own_headers(children, true)}

  defp own_header({tag, attrs, children}, inside?),
    do: {tag, attrs, own_headers(children, inside? or tag in ["article", "main"])}

  defp own_header(node, _inside?), do: node

  # The blocks of `nodes` are kept in reverse beside the loose words since the last one, which the
  # next block closes as a paragraph.
  defp walk(read, nodes), do: Enum.reduce(nodes, read, &node/2)

  defp add(read, block), do: {[], [block | closed(read)]}

  defp closed({loose, blocks}) do
    case squish(loose) do
      "" -> blocks
      text -> [%{type: :paragraph, text: text} | blocks]
    end
  end

  defp node(text, {loose, blocks}) when is_binary(text), do: {[text, " " | loose], blocks}
  defp node({:comment, _text}, read), do: read
  defp node({tag, _attrs, _children}, read) when tag in @dropped, do: {[], closed(read)}

  defp node({tag, _attrs, children}, read) when is_map_key(@headings, tag),
    do: add(read, %{type: :heading, level: @headings[tag], text: text(children)})

  defp node({tag, _attrs, children}, read) when tag in @items,
    do: read |> add(:item) |> walk(children) |> add(:item_end)

  defp node({tag, _attrs, children}, read) when tag in @paragraphs,
    do: add(read, %{type: :paragraph, text: text(children)})

  defp node({"pre", _attrs, children}, read) do
    code = children |> verbatim() |> IO.iodata_to_binary()
    add(read, %{type: :code, text: code, language: code_language(children)})
  end

  defp node({"table", _attrs, children}, read), do: add(read, table(children))

  defp node({tag, _attrs, children}, {loose, blocks} = read) do
    case tag in @parts or block_children?(children) do
      true -> {[], {[], closed(read)} |> walk(children) |> closed()}
      false -> {words(children, loose), blocks}
    end
  end

  defp block_children?(children),
    do:
      Enum.any?(children, fn
        {tag, _attrs, _children} ->
          tag in @dropped or tag in @paragraphs or tag in @items or tag in @parts or
            is_map_key(@headings, tag) or tag in ["pre", "table"]

        _text ->
          false
      end)

  defp table(children) do
    rows = rows(children)

    case rows do
      [{:th, header} | rest] ->
        %{type: :table, header: header, rows: Enum.map(rest, &elem(&1, 1))}

      rows ->
        %{type: :table, header: nil, rows: Enum.map(rows, &elem(&1, 1))}
    end
  end

  defp rows(children) do
    Enum.flat_map(children, fn
      {tag, _attrs, inner} when tag in ["thead", "tbody", "tfoot"] -> rows(inner)
      {"tr", _attrs, cells} -> List.wrap(row(cells))
      _other -> []
    end)
  end

  defp row(cells) do
    case for {tag, _attrs, inner} <- cells, tag in ["td", "th"], do: {tag, text(inner)} do
      [] -> nil
      cells -> {row_kind(cells), Enum.map(cells, &elem(&1, 1))}
    end
  end

  defp row_kind(cells), do: if(Enum.all?(cells, &(elem(&1, 0) == "th")), do: :th, else: :td)

  defp text(children), do: children |> words([]) |> squish()

  # The words of `nodes` in reverse, a space before each, in one pass however deep the tags stand.
  defp words(nodes, words), do: Enum.reduce(nodes, words, &word/2)

  defp word(text, words) when is_binary(text), do: [text, " " | words]
  defp word({:comment, _text}, words), do: words
  defp word({tag, _attrs, _children}, words) when tag in @dropped, do: words
  defp word({_tag, _attrs, children}, words), do: words(children, words)

  defp verbatim(children) do
    Enum.map(children, fn
      text when is_binary(text) -> text
      {:comment, _text} -> ""
      {_tag, _attrs, inner} -> verbatim(inner)
    end)
  end

  defp code_language([{"code", attrs, _children} | _rest]) do
    Enum.find_value(attrs, fn
      {"class", classes} ->
        classes |> String.split() |> Enum.find_value(&language_class/1)

      _attr ->
        nil
    end)
  end

  defp code_language(_children), do: nil

  defp language_class("language-" <> language), do: language
  defp language_class("lang-" <> language), do: language
  defp language_class(_class), do: nil

  defp squish(words),
    do: words |> Enum.reverse() |> IO.iodata_to_binary() |> String.split() |> Enum.join(" ")

  defp title(tree) do
    case find(tree, "title") do
      {_tag, _attrs, children} -> blank_nil(text(children))
      nil -> nil
    end
  end

  defp first_heading([%{type: :heading, text: text} | _rest]), do: text
  defp first_heading(_blocks), do: nil

  defp lang(tree) do
    case find(tree, "html") do
      {_tag, attrs, _children} ->
        attrs |> List.keyfind("lang", 0, {"lang", nil}) |> elem(1) |> blank_nil()

      nil ->
        nil
    end
  end

  defp find(nodes, wanted) when is_list(nodes), do: Enum.find_value(nodes, &find(&1, wanted))
  defp find({wanted, _attrs, _children} = node, wanted), do: node
  defp find({_tag, _attrs, children}, wanted), do: find(children, wanted)
  defp find(_text, _wanted), do: nil

  defp blank_nil(nil), do: nil
  defp blank_nil(text), do: if(String.trim(text) == "", do: nil, else: String.trim(text))
end
