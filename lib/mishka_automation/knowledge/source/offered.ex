# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Offered do
  @moduledoc """
  The clean text of a page, where its site offers one: the same page as Markdown, without the menus and buttons around it. Three
  ways, all of them read before the HTML is:

    * the site answers Markdown to a request that asks for it first (`asking/1`);
    * the page names it in its head, `<link rel="alternate" type="text/markdown" href="...">` (`named/2`);
    * a list for models, `llms.txt`, stands beside the page and names it (`list/2`, `pages/2`), as ExDoc's docs do.

  Everything goes the same safe way out as the page itself (`MishkaCmsCore.Runtime.SafeFetch`), under the same limits, and a list
  is waited for 5 seconds at most. What comes back is read like any other page: it may be an error page, and its words are as
  foreign as the page's.
  """

  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.{Markdown, Skills}
  alias MishkaCmsCore.Runtime.SafeFetch

  @list_wait 5_000
  @most_listed 5_000
  @dates ~w(last_updated last_modified last_reviewed updated updated_at modified date published published_at)
  @styles [".html", "", "/"]

  @doc "`options` of a fetch, asking for Markdown before HTML."
  @spec asking(keyword()) :: keyword()
  def asking(options) do
    accept = {"accept", "text/markdown, text/html;q=0.9, */*;q=0.8"}

    Keyword.update(options, :req_options, [headers: [accept]], fn own ->
      Keyword.update(own, :headers, [accept], &[accept | &1])
    end)
  end

  @doc "What `url` answers, or why not, as `SafeFetch.download/2` says it."
  @spec body(String.t(), keyword()) :: {:ok, binary()} | {:error, String.t() | atom()}
  # sobelow_skip ["Traversal.FileModule"]
  def body(url, options) do
    with {:ok, path} <- SafeFetch.download(url, options),
         {:ok, bytes} <- File.read(path) do
      File.rm(path)
      {:ok, bytes}
    end
  end

  @doc "The address of the list beside `url`."
  @spec list_address(String.t()) :: String.t()
  def list_address(url), do: url |> URI.merge("llms.txt") |> URI.to_string()

  @doc "The Markdown pages the list beside `url` names, each a whole address on the same host; none when there is no list."
  @spec list(String.t(), keyword()) :: [String.t()]
  def list(url, options) do
    address = list_address(url)

    options =
      Keyword.merge(options, timeout: @list_wait, content_types: ["text/plain", "text/markdown"])

    case body(address, options) do
      {:ok, bytes} -> listed(bytes, address)
      {:error, _no_list} -> []
    end
  end

  @doc """
  The Markdown pages that the list `text` at `address` names.

      iex> list = "# Mugs\\n\\n- [Read me](readme.md)\\n- [Mug](Mug.md#new): a mug\\n- [Shop](https://shop.example.org/a.md)"
      iex> MishkaAutomation.Knowledge.Source.Offered.listed(list, "https://docs.example.com/mugs/llms.txt")
      ["https://docs.example.com/mugs/readme.md", "https://docs.example.com/mugs/Mug.md"]
  """
  @spec listed(String.t(), String.t()) :: [String.t()]
  def listed(text, address) do
    %URI{host: host} = base = URI.parse(address)

    Parser.Markdown.inside(text).links
    |> Enum.flat_map(fn link ->
      with {:ok, link} <- URI.new(link),
           %URI{scheme: "https", host: ^host, path: path} = link when is_binary(path) <-
             URI.merge(base, link),
           true <- String.ends_with?(path, ".md") do
        [URI.to_string(%{link | fragment: nil})]
      else
        _elsewhere -> []
      end
    end)
    |> Enum.uniq()
    |> Enum.take(@most_listed)
  end

  @doc """
  Each page and its Markdown, out of the Markdown pages a list names and the addresses of pages that are known (the page in hand
  and its links). The known ones show how the site names a page whose Markdown is `Mug.md`: `Mug.html`, `Mug` or `Mug/`. With none
  of them the Markdown stands for itself. `Mug.html.md` is always the one of `Mug.html`.

      iex> alias MishkaAutomation.Knowledge.Source.Offered
      iex> Offered.pages(["https://example.com/Mug.md"], ["https://example.com/Mug.html", "https://example.com/Cup.html"])
      %{"https://example.com/Mug.html" => "https://example.com/Mug.md"}
      iex> Offered.pages(["https://example.com/Mug.md"], [])
      %{"https://example.com/Mug.md" => "https://example.com/Mug.md"}
  """
  @spec pages([String.t()], [String.t()]) :: %{String.t() => String.t()}
  def pages(listed, known) do
    known = MapSet.new(known)
    shared = fn style -> Enum.count(listed, &MapSet.member?(known, page(&1, style))) end
    best = Enum.max_by(@styles, shared)
    style = if shared.(best) > 0, do: best, else: ".md"

    Map.new(listed, &{page(&1, style), &1})
  end

  defp page(markdown, style) do
    bare = String.replace_suffix(markdown, ".md", "")
    if String.ends_with?(bare, ".html"), do: bare, else: bare <> style
  end

  @doc "The Markdown that a web page at `url` names in its head, or nil. `page` is its tree."
  @spec named(LazyHTML.t(), String.t()) :: String.t() | nil
  def named(page, url) do
    with [href | _more] <-
           page
           |> LazyHTML.query(~s(link[rel~="alternate"][type="text/markdown"]))
           |> LazyHTML.attribute("href"),
         {:ok, href} <- URI.new(href),
         %URI{host: host} = named <- URI.merge(url, href),
         true <- host == URI.parse(url).host do
      URI.to_string(named)
    else
      _none -> nil
    end
  end

  @doc """
  The settings some sites write over a Markdown page, between two `---` lines: its `title` and its `date`, each nil when it is not
  there, and the page without them.

      iex> MishkaAutomation.Knowledge.Source.Offered.front("---\\ntitle: \\"Mugs\\"\\nlast_updated: 2026-12-01\\n---\\n\\nA mug.")
      %{title: "Mugs", date: ~D[2026-12-01], text: "A mug."}
      iex> MishkaAutomation.Knowledge.Source.Offered.front("A mug.")
      %{title: nil, date: nil, text: "A mug."}
  """
  @spec front(String.t()) :: %{title: String.t() | nil, date: Date.t() | nil, text: String.t()}
  def front(text) do
    with {:ok, front, page} <- Markdown.front(text),
         {:ok, %{} = settings} <- Skills.settings(front) do
      %{
        title: title(settings["title"]),
        date: Enum.find_value(@dates, &date(settings[&1])),
        text: String.trim_leading(page)
      }
    else
      _no_settings -> %{title: nil, date: nil, text: text}
    end
  end

  defp title(title) when is_binary(title) and title != "", do: title
  defp title(_none), do: nil

  defp date(<<day::binary-size(10), _time::binary>>) do
    case Date.from_iso8601(day) do
      {:ok, date} -> date
      _error -> nil
    end
  end

  defp date(_none), do: nil
end
