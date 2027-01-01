# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.PageText do
  @moduledoc """
  A text with HTML in it, such as the content of a post, as a person reads it on a decision card: its
  words without the tags, a link's address behind its words and a picture as what it shows and its
  address.

  Nothing a yes writes may be hidden by it (ADR 0061), so a text is read this way only when its HTML is
  headings, paragraphs, lists, tables, emphasis, links and pictures and nothing else. One that holds a
  script, a comment, an `onclick`, a `style`, a tag that is no HTML or one that is not closed stays as it
  is written.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Html

  @inline ~w(a abbr b cite code del dfn em i img ins kbd mark q s samp small span strong sub sup time u var)
  @blocks ~w(article blockquote br caption col colgroup dd div dl dt figcaption figure h1 h2 h3 h4 h5 h6
             hr li ol p pre section table tbody td tfoot th thead tr ul)
  @known MapSet.new(@inline ++ @blocks)

  # What says nothing to a reader; an address and a picture's words are said.
  @unsaid ~w(class id target rel lang dir width height loading decoding colspan rowspan scope start)
  @said %{"a" => ["href"], "img" => ["src", "alt"]}

  @doc """
  The words of `text`, or `:as_written` when it holds no HTML, or HTML its words would not tell.

      iex> alias MishkaAutomation.Tools.PageText
      iex> PageText.words(~s(<h2>Teapot</h2><p>Holds <b>one</b> litre, <a href="https://a.example">see</a>.</p>))
      {:read, "Teapot Holds one litre, see (https://a.example)."}
      iex> PageText.words("1 < 2 and so on")
      :as_written
      iex> PageText.words(~s|<p onclick="x()">Tea</p>|)
      :as_written
  """
  @spec words(String.t()) :: {:read, String.t()} | :as_written
  def words(text) do
    with true <- text =~ ~r/<[a-z]/i and not (text =~ ~r/<[!?]/),
         {:ok, page} <- Html.fragment(text),
         tree = LazyHTML.to_tree(page),
         true <- Enum.all?(tree, &told?/1) and whole?(text, tree) do
      {:read, tree |> Enum.map_join(&said/1) |> String.split() |> Enum.join(" ")}
    else
      _no_html_or_more -> :as_written
    end
  end

  # Whether the words tell all a node holds.
  defp told?(text) when is_binary(text), do: true

  defp told?({tag, attributes, children}) do
    tag in @known and Enum.all?(attributes, fn {name, _value} -> known?(tag, name) end) and
      Enum.all?(children, &told?/1)
  end

  defp told?(_comment), do: false

  defp known?(tag, name), do: name in @unsaid or name in Map.get(@said, tag, [])

  # A parser leaves out what it cannot read: a tag that is not closed, an attribute given twice.
  defp whole?(text, tree) do
    nodes = nodes(tree)
    read = Enum.frequencies(for {tag, _attributes, _children} <- nodes, do: tag)
    addresses = for {_tag, attributes, _children} <- nodes, {name, _} <- attributes, do: name

    Enum.all?(written(text, ~r/<([a-z][^\s\/>]*)/i), fn {tag, times} ->
      times <= Map.get(read, tag, 0)
    end) and
      Enum.all?(written(text, ~r/<\/([^\s>]*)/), fn {tag, _times} -> tag in @known end) and
      Enum.all?(written(text, ~r/\s(href|src|alt)\s*=/i), fn {name, times} ->
        times <= Enum.count(addresses, &(&1 == name))
      end)
  end

  defp written(text, pattern) do
    pattern
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.frequencies_by(fn [name] -> String.downcase(name) end)
  end

  defp nodes(tree) do
    Enum.flat_map(tree, fn
      {_tag, _attributes, children} = node -> [node | nodes(children)]
      _text -> []
    end)
  end

  defp said(text) when is_binary(text), do: text

  defp said({"a", attributes, children}) do
    words = Enum.map_join(children, &said/1)

    case List.keyfind(attributes, "href", 0) do
      {"href", href} when href != "" -> if words == href, do: href, else: "#{words} (#{href})"
      _no_address -> words
    end
  end

  defp said({"img", attributes, _children}) do
    what = for name <- ["alt", "src"], {^name, "" <> value} <- attributes, value != "", do: value

    " (" <>
      plain("default", gettext_noop("Picture: {$what}"), what: Enum.join(what, ", ")) <> ") "
  end

  defp said({tag, _attributes, children}) when tag in @inline,
    do: Enum.map_join(children, &said/1)

  defp said({_block, _attributes, children}), do: " " <> Enum.map_join(children, &said/1) <> " "
end
