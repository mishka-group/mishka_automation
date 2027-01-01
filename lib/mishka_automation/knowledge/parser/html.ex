# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Html do
  @moduledoc """
  The core parser `html`, through `LazyHTML` (the browser engine's parser, lexbor): a page's
  headings, paragraphs, lists, tables and preformatted code, in order. What is not the page's
  words is dropped: scripts, styles, templates, forms, frames, pictures and the page's
  navigation, header, footer and side bars. A header inside `<article>` or `<main>` is the
  text's own, often with its title, so its words stay. The title is the page's `<title>`, else its first
  `<h1>`; the language is the `lang` of `<html>`.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "html",
    label: "HTML",
    summary: "Reads a web page's words, without its menus, scripts and styles.",
    media_types: ["text/html", "application/xhtml+xml"]

  @dropped ~w(script style noscript template svg canvas iframe object embed form button select
              textarea input nav header footer aside head img picture video audio map)
  @headings %{"h1" => 1, "h2" => 2, "h3" => 3, "h4" => 4, "h5" => 5, "h6" => 6}
  @inline_blocks ~w(p blockquote figcaption dt dd address summary)

  @impl true
  def parse(binary, _options) when is_binary(binary) do
    case String.valid?(binary) do
      true ->
        tree = binary |> LazyHTML.from_document() |> LazyHTML.to_tree() |> own_headers(false)
        blocks = tree |> walk([]) |> Enum.reverse()

        {:ok,
         %{title: title(tree) || first_heading(blocks), language: lang(tree), blocks: blocks}}

      false ->
        {:error, "The page is not UTF-8, so it cannot be read."}
    end
  end

  # A header inside the page's main text is read as a plain division, and the page's own is dropped.
  defp own_headers(nodes, inside?), do: Enum.map(nodes, &own_header(&1, inside?))

  defp own_header({"header", attrs, children}, true),
    do: {"div", attrs, own_headers(children, true)}

  defp own_header({tag, attrs, children}, inside?),
    do: {tag, attrs, own_headers(children, inside? or tag in ["article", "main"])}

  defp own_header(node, _inside?), do: node

  # The blocks of `nodes`, kept in reverse, with the loose words between blocks a paragraph.
  defp walk(nodes, blocks) do
    {loose, blocks} =
      Enum.reduce(nodes, {[], blocks}, fn node, {loose, blocks} ->
        case read(node) do
          {:inline, text} -> {[text | loose], blocks}
          {:blocks, found} -> {[], found ++ loose_block(loose, blocks)}
        end
      end)

    loose_block(loose, blocks)
  end

  defp loose_block([], blocks), do: blocks

  defp loose_block(loose, blocks) do
    case loose |> Enum.reverse() |> Enum.join(" ") |> squish() do
      "" -> blocks
      text -> [%{type: :paragraph, text: text} | blocks]
    end
  end

  defp read(text) when is_binary(text), do: {:inline, text}
  defp read({:comment, _text}), do: {:inline, ""}
  defp read({tag, _attrs, _children}) when tag in @dropped, do: {:blocks, []}

  defp read({tag, _attrs, children}) when is_map_key(@headings, tag),
    do: {:blocks, [%{type: :heading, level: @headings[tag], text: text(children)}]}

  defp read({tag, _attrs, children}) when tag in @inline_blocks,
    do: {:blocks, [%{type: :paragraph, text: text(children)}]}

  defp read({tag, _attrs, children}) when tag in ["ul", "ol", "dl"],
    do: {:blocks, [%{type: :list, items: for({"li", _a, item} <- children, do: text(item))}]}

  defp read({"pre", _attrs, children}),
    do: {:blocks, [%{type: :code, text: verbatim(children), language: code_language(children)}]}

  defp read({"table", _attrs, children}), do: {:blocks, [table(children)]}
  defp read({"br", _attrs, _children}), do: {:inline, " "}

  defp read({tag, _attrs, children}) do
    case block_children?(children) do
      true -> {:blocks, walk(children, [])}
      false -> inline(tag, children)
    end
  end

  defp inline(tag, children) when tag in ~w(div section article main body html li td th),
    do: {:blocks, [%{type: :paragraph, text: text(children)}]}

  defp inline(_tag, children), do: {:inline, text(children)}

  defp block_children?(children),
    do:
      Enum.any?(children, fn
        {tag, _attrs, _children} ->
          tag in @dropped or tag in @inline_blocks or is_map_key(@headings, tag) or
            tag in ~w(ul ol dl pre table div section article main body li)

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
      {"tr", _attrs, cells} -> [row(cells)]
      _other -> []
    end)
  end

  defp row(cells) do
    kept = for {tag, _attrs, inner} <- cells, tag in ["td", "th"], do: {tag, text(inner)}
    kind = if kept != [] and Enum.all?(kept, &(elem(&1, 0) == "th")), do: :th, else: :td
    {kind, Enum.map(kept, &elem(&1, 1))}
  end

  defp text(children), do: children |> Enum.map_join(" ", &words/1) |> squish()

  defp words(text) when is_binary(text), do: text
  defp words({tag, _attrs, _children}) when tag in @dropped, do: ""
  defp words({"br", _attrs, _children}), do: " "
  defp words({_tag, _attrs, children}), do: text(children)
  defp words(_comment), do: ""

  defp verbatim(children) do
    Enum.map_join(children, fn
      text when is_binary(text) -> text
      {_tag, _attrs, inner} -> verbatim(inner)
      _comment -> ""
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

  defp squish(text), do: text |> String.split() |> Enum.join(" ")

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
