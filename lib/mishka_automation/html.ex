# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Html do
  @moduledoc """
  The one way to read HTML here. A page comes from outside, so its nesting is limited before the library reads it
  (`MishkaAutomation.Html.Nesting`), as browsers do. What comes back is a `LazyHTML`, to query or to walk.

  A caller that gets `{:error, sentence}` has no page: it says the sentence, or has no result. It never goes on with
  the text as it came.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Html.Nesting

  @doc """
  A whole page.

      iex> {:ok, page} = MishkaAutomation.Html.document("<title>Mugs</title><p>Blue")
      iex> page |> LazyHTML.query("title") |> LazyHTML.text()
      "Mugs"
      iex> MishkaAutomation.Html.document(String.duplicate("<div>", 5_000))
      {:error, "This page is nested too deeply to be read."}
  """
  @spec document(binary()) :: {:ok, LazyHTML.t()} | {:error, String.t()}
  def document(html), do: read(html, &LazyHTML.from_document/1)

  @doc """
  A part of a page, such as the content of a post.

      iex> {:ok, part} = MishkaAutomation.Html.fragment("<p>Blue</p> mugs")
      iex> LazyHTML.to_tree(part)
      [{"p", [], ["Blue"]}, " mugs"]
  """
  @spec fragment(binary()) :: {:ok, LazyHTML.t()} | {:error, String.t()}
  def fragment(html), do: read(html, &LazyHTML.from_fragment/1)

  defp read(html, reader) do
    case Nesting.allowed?(html) do
      true ->
        {:ok, reader.(html)}

      false ->
        {:error, plain("default", gettext_noop("This page is nested too deeply to be read."), [])}
    end
  end
end
