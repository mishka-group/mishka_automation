# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageList do
  @moduledoc """
  The pages and the layouts of a site, for the assistant of the page editor (#412, the hub's `pages.find`):
  found by words of their title, name or address, each with the `source` and the `id` that
  `builder:document:read` and `:apply` take (`MishkaAutomation.Builder.OtherDocument`).

  Each kind is read as the caller, and only for one who may open its editor
  (`MishkaCmsCore.Runtime.Authoring.Section.allowed?/2`). An answer holds the eight that fit best of each.
  One query a kind.
  """

  require Ash.Query

  alias MishkaAutomation.Builder.Fitting
  alias MishkaAutomation.Scope
  alias MishkaCmsCore.EveryPage
  alias MishkaCmsCore.Runtime.Authoring.Section
  alias MishkaCmsCore.Runtime.{Layout, Page}

  @tool "pages.find"
  @told 8

  @doc "The hub's tool that finds a page or a layout."
  @spec tool() :: String.t()
  def tool, do: @tool

  @doc "The pages and the layouts that fit `text`, best first, or the first by name without it. See the moduledoc."
  @spec search(String.t() | nil, %{actor: map(), site_id: String.t()}) ::
          {:ok, map()} | {:error, term()}
  def search(text, ctx) do
    words = Fitting.words(text)

    with {:ok, pages} <- read("page", Page, [:id, :name, :title, :path, :language], ctx),
         {:ok, layouts} <- read("layout", Layout, [:id, :name], ctx) do
      {:ok,
       %{
         pages: pages |> best(words, &page_words/1) |> Enum.map(&page/1),
         layouts: layouts |> best(words, &{&1.name || "", ""}) |> Enum.map(&layout/1),
         note: note(length(pages) > @told or length(layouts) > @told)
       }}
    end
  end

  defp read(kind, resource, fields, %{actor: actor, site_id: site_id}) do
    case Section.allowed?(actor, kind) do
      true ->
        resource
        |> Ash.Query.for_read(Scope.action(actor, :read), %{}, Scope.opts(actor, site_id))
        |> Ash.Query.filter(site_id == ^site_id)
        |> Ash.Query.select(fields)
        |> Ash.Query.sort(name: :asc)
        |> EveryPage.read()

      false ->
        {:ok, []}
    end
  end

  defp best(rows, words, text), do: rows |> Fitting.best(words, text) |> Enum.take(@told)

  defp page_words(page), do: {page.title || "", "#{page.name} #{page.path}"}

  defp page(page) do
    %{
      source: "page",
      id: page.id,
      title: page.title || page.name,
      address: page.path,
      language: page.language
    }
  end

  defp layout(layout), do: %{source: "layout", id: layout.id, name: layout.name}

  defp note(true),
    do: "There are more: call again with other words. A page's menu stands in its layout."

  defp note(false), do: "A page's menu stands in its layout."
end
