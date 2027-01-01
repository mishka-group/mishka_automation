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
  `<h1>`; the language is the `lang` of `<html>`; the day is the one of its `article:modified_time` or
  `article:published_time`, its structured data or its first `<time>`.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "html",
    label: "HTML",
    summary: "Reads a web page's words, without its menus, scripts and styles.",
    media_types: ["text/html", "application/xhtml+xml"]

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.Parser

  @unseen ~w(sr-only visually-hidden screen-reader-text)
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

    %{
      title: title(tree) || first_heading(blocks),
      language: lang(tree),
      blocks: blocks,
      date: day(tree),
      linked: linked(tree)
    }
  end

  # The share of the page's letters that stand in a link, in one pass.
  defp linked(tree) do
    {inside, all} = letters(tree, false, {0, 0})
    if all == 0, do: 0.0, else: inside / all
  end

  defp letters(nodes, link?, counts), do: Enum.reduce(nodes, counts, &letter(&1, link?, &2))

  defp letter(text, link?, {inside, all}) when is_binary(text) do
    size = text |> String.split() |> Enum.map(&String.length/1) |> Enum.sum()
    {if(link?, do: inside + size, else: inside), all + size}
  end

  defp letter({:comment, _text}, _link?, counts), do: counts
  defp letter({tag, _attrs, _children}, _link?, counts) when tag in @dropped, do: counts

  defp letter({tag, _attrs, children}, link?, counts),
    do: letters(children, link? or tag == "a", counts)

  # The day of the page, the one it changed on before the one it came out on.
  defp day(tree) do
    days = days(tree, %{})
    Enum.find_value([:modified, :published, :time], &days[&1])
  end

  defp days(nodes, days), do: Enum.reduce(nodes, days, &day/2)

  defp day({"meta", attrs, _children}, days) do
    attrs = Map.new(attrs)

    case attrs["property"] || attrs["name"] || attrs["itemprop"] do
      "article:modified_time" ->
        dated(days, :modified, attrs["content"])

      name when name in ["article:published_time", "date", "datePublished"] ->
        dated(days, :published, attrs["content"])

      _other ->
        days
    end
  end

  defp day({"time", attrs, _children}, days),
    do: dated(days, :time, attrs |> Map.new() |> Map.get("datetime"))

  defp day({"script", attrs, [data]}, days) when is_binary(data) do
    with "application/ld+json" <- attrs |> Map.new() |> Map.get("type"),
         {:ok, data} <- JSON.decode(data) do
      about =
        data
        |> List.wrap()
        |> Enum.flat_map(&[&1 | List.wrap(is_map(&1) && &1["@graph"])])
        |> Enum.filter(&is_map/1)

      Enum.reduce(about, days, fn one, days ->
        days |> dated(:modified, one["dateModified"]) |> dated(:published, one["datePublished"])
      end)
    else
      _other -> days
    end
  end

  defp day({_tag, _attrs, children}, days), do: days(children, days)
  defp day(_text, days), do: days

  defp dated(days, kind, <<day::binary-size(10), _time::binary>>)
       when not is_map_key(days, kind) do
    case Date.from_iso8601(day) do
      {:ok, date} -> Map.put(days, kind, date)
      {:error, _not_a_day} -> days
    end
  end

  defp dated(days, _kind, _none), do: days

  # A header inside the page's main text is read as a plain division, and the page's own is dropped.
  defp own_headers(nodes, inside?), do: Enum.map(nodes, &own_header(&1, inside?))

  defp own_header({"header", attrs, children}, true),
    do: {"div", attrs, own_headers(children, true)}

  # An icon's name, which only a screen reader says ("View Source"), is no text of the page.
  defp own_header({"a", attrs, children}, inside?),
    do: {"a", attrs, children |> Enum.reject(&unseen?/1) |> own_headers(inside?)}

  defp own_header({tag, attrs, children}, inside?),
    do: {tag, attrs, own_headers(children, inside? or tag in ["article", "main"])}

  defp own_header(node, _inside?), do: node

  defp unseen?({"span", attrs, _children}) do
    classes = attrs |> List.keyfind("class", 0, {"class", ""}) |> elem(1) |> String.split()
    Enum.any?(classes, &(&1 in @unseen))
  end

  defp unseen?(_node), do: false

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
