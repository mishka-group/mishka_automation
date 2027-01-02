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
    with true <- String.contains?(text, "<"),
         {:ok, page} <- Html.fragment(text),
         tree = LazyHTML.to_tree(page),
         true <- Enum.any?(tree, &is_tuple/1) and Enum.all?(tree, &told?/1),
         # A parser leaves out what it cannot read: a tag that is not closed, an attribute given twice. So what it read,
         # written again, has to be the text, letter by letter.
         true <- Enum.any?([">", "/>", " />"], &(written(tree, &1) == text)) do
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

  # `tree` as people write HTML, each element with no end as `close` ends it.
  defp written(nodes, close) when is_list(nodes), do: Enum.map_join(nodes, &written(&1, close))

  defp written(text, _close) when is_binary(text),
    do:
      text
      |> String.replace("&", "&amp;")
      |> String.replace("<", "&lt;")
      |> String.replace(">", "&gt;")

  defp written({tag, attributes, children}, close) do
    attributes =
      for {name, value} <- attributes do
        value = value |> String.replace("&", "&amp;") |> String.replace("\"", "&quot;")
        ~s( #{name}="#{value}")
      end

    if tag in ~w(br col hr img),
      do: "<#{tag}#{attributes}" <> close,
      else: "<#{tag}#{attributes}>" <> written(children, close) <> "</#{tag}>"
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
