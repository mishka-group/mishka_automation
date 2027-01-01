# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Texts do
  @moduledoc """
  The words and the links of a value, paragraph by paragraph, for a check that reads a text
  (`MishkaAutomation.Evals.Check.Links`, `MishkaAutomation.Evals.Check.Spelling`): Markdown, HTML,
  an editor's document (`%{"type" => "doc"}`), or a map or list that holds any of these. Code is
  left out, since neither its words nor its addresses are the text's, and so are the marks of Markdown
  and HTML.

  `where` names the place as a person looks for it: the field, then the paragraph, "content,
  paragraph 6". A value of one paragraph names none.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.Parser.Markdown

  @breaks ~r{</(?:p|h[1-6]|li|blockquote|pre|td|th|figcaption)>|<br\s*/?>}i
  @tags ~r{</?(?:p|h[1-6]|ul|ol|li|a|div|br|strong|em|blockquote|img|table|section|article)[\s/>]}i
  @address ~r/https?:\/\/(?:\[[0-9a-f:.]+\][^\s<>"'`\\|)\]}]*|[^\s<>"'`\\|)\]}]+)/iu
  @beside ~w(card made usage)

  @typedoc "One paragraph: where it is, its words, and the addresses it leads to."
  @type part :: %{where: String.t(), text: String.t(), links: [String.t()]}

  @doc """
  The paragraphs of `value`, in order, an empty one left out. A part that cannot be read answers why: a check then has no
  result, since it would judge what it did not see.

      iex> MishkaAutomation.Evals.Check.Texts.parts("See [it](https://example.com/a).")
      {:ok, [%{where: "", text: "See it.", links: ["https://example.com/a"]}]}
  """
  @spec parts(term()) :: {:ok, [part()]} | {:error, String.t()}
  def parts(value) do
    found = read(value, [])

    case for %{unread: sentence} <- found, do: sentence do
      [sentence | _more] -> {:error, sentence}
      [] -> {:ok, Enum.reject(found, &(&1.text == "" and &1.links == []))}
    end
  end

  # An editor's document, or its JSON as the core keeps it.
  defp read(%{"type" => "doc", "content" => blocks}, at) when is_list(blocks),
    do: blocks |> Enum.map(&piece/1) |> placed(at)

  defp read(%{} = map, at) do
    map
    |> Map.drop(@beside)
    |> Enum.sort()
    |> Enum.flat_map(fn {name, value} -> read(value, at ++ [to_string(name)]) end)
  end

  defp read(list, at) when is_list(list) do
    list
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {value, index} -> read(value, at ++ [to_string(index)]) end)
  end

  defp read("{" <> _rest = text, at) do
    case JSON.decode(text) do
      {:ok, %{} = map} -> read(map, at)
      _no_json -> written(text, at)
    end
  end

  defp read(text, at) when is_binary(text), do: written(text, at)
  defp read(_other, _at), do: []

  defp written(text, at) do
    case Regex.match?(@tags, text) do
      true -> text |> String.split(@breaks) |> Enum.map(&html/1) |> placed(at)
      false -> text |> markdown() |> placed(at)
    end
  end

  defp html(piece) do
    case Html.fragment(piece) do
      {:ok, read} ->
        %{
          text: read |> LazyHTML.text() |> squeezed(),
          links:
            (read |> LazyHTML.query("a[href]") |> LazyHTML.attribute("href")) ++
              (read |> LazyHTML.query("img[src]") |> LazyHTML.attribute("src"))
        }

      {:error, sentence} ->
        %{text: "", links: [], unread: sentence}
    end
  end

  defp markdown(text) do
    case Markdown.parse(text, []) do
      {:ok, %{blocks: blocks}} -> Enum.flat_map(blocks, &block/1)
      {:error, _why} -> []
    end
  end

  defp block(%{type: :code}), do: [%{text: "", links: []}]
  defp block(%{type: :list, items: items}), do: Enum.map(items, &words/1)

  defp block(%{type: :table, header: header, rows: rows}),
    do: [[header || [] | rows] |> List.flatten() |> Enum.join(". ") |> words()]

  defp block(%{text: text}), do: [words(text)]
  defp block(_other), do: []

  defp words(text) do
    %{text: text, links: links} = Markdown.inside(text)

    bare =
      for [link] <- Regex.scan(@address, text), do: String.replace(link, ~r/[.,;:!?*_]+$/, "")

    %{text: text, links: Enum.uniq(links ++ bare)}
  end

  defp piece(%{"type" => type}) when type in ["codeBlock", "code_block"],
    do: %{text: "", links: []}

  defp piece(node) do
    found = leaves(node)

    %{
      text: for({:text, text} <- found, into: "", do: text) |> squeezed(),
      links: for({:link, link} <- found, do: link)
    }
  end

  defp leaves(%{"type" => "text", "text" => text} = leaf) when is_binary(text) do
    links = for %{"attrs" => %{"href" => href}} <- leaf["marks"] || [], do: {:link, href}
    [{:text, text} | links]
  end

  defp leaves(%{} = node) do
    own = for key <- ["href", "src"], link = get_in(node, ["attrs", key]), do: {:link, link}
    own ++ Enum.flat_map(node["content"] || [], &leaves/1) ++ [{:text, " "}]
  end

  defp leaves(_other), do: []

  defp squeezed(text), do: text |> String.replace(~r/\s+/u, " ") |> String.trim()

  # A place is said by its paragraph only where there is more than one.
  defp placed([part], at), do: [Map.put(part, :where, Enum.join(at, ", "))]

  defp placed(parts, at) do
    for {part, index} <- Enum.with_index(parts, 1) do
      paragraph = plain("default", gettext_noop("paragraph {$n}"), n: index)
      Map.put(part, :where, Enum.join(at ++ [paragraph], ", "))
    end
  end
end
