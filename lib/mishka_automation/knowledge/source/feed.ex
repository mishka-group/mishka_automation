# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Feed do
  @moduledoc """
  The source `feed` (#238): an RSS 2.0 or Atom feed, read again on the schedule of its
  `MishkaAutomation.KnowledgeSource` row. Each entry, keyed by its `id` (`guid`) or its link,
  becomes a note with its text: Atom's `content`, RSS's `content:encoded`, else its summary
  (`summary`, `description`). An entry with no text is read from its link when it is captured
  (`MishkaAutomation.Knowledge.Source.Link`). At most 200 entries are read from one feed.

  The feed is fetched through the CMS's guarded way out, as a crawled page is
  (`MishkaAutomation.Knowledge.Source.Crawl.fetch_options/1`, at most 5 MB), and read by OTP's
  SAX parser (`:xmerl_sax_parser`), which makes no atoms from what it reads. A feed that declares
  a document type or an entity of its own is refused before it is parsed, and the parser itself
  refuses entities and external ones, so neither an entity bomb nor a file of the server can be
  reached through one.

  A feed drops its old entries by itself, so a run is never `complete`: an entry that leaves the
  feed is not gone from its site.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "feed",
    label: "A feed",
    summary: "An RSS or Atom feed, read on a schedule.",
    mode: :capture,
    kind: :article

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Source.{Away, Crawl, Link}
  alias MishkaCmsCore.Runtime.SafeFetch

  @max_entries 200
  @max_text 200_000
  @types [
    "application/atom+xml",
    "application/rss+xml",
    "application/rdf+xml",
    "application/xml",
    "text/xml",
    "text/*"
  ]
  @items ["item", "entry"]
  @fields %{
    "title" => :title,
    "link" => :link,
    "guid" => :id,
    "id" => :id,
    "encoded" => :content,
    "content" => :content,
    "description" => :summary,
    "summary" => :summary
  }

  @impl true
  def check_source(%{address: address}) when is_binary(address),
    do: Link.check(%{url: address})

  def check_source(_source), do: Link.check(%{})

  @impl true
  def check(%{text: text}) when is_binary(text) and text != "", do: :ok
  def check(%{url: url}) when is_binary(url), do: Link.check(%{url: url})
  def check(_input), do: {:error, gettext("There is no text to keep in it.")}

  @impl true
  def fetch(%{text: text} = input, _context) when is_binary(text) and text != "" do
    url = input[:url] || ""

    {:ok,
     %{
       title: input[:title],
       text: text,
       format: :html,
       source: url |> String.replace_prefix("https://", "") |> String.slice(0, 300),
       tags: host_tag(url)
     }}
  end

  def fetch(%{url: url} = input, context) do
    with {:ok, page} <- Link.fetch(%{url: url}, context),
         do: {:ok, %{page | title: input[:title] || page.title}}
  end

  defp host_tag(url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> [String.replace_prefix(host, "www.", "")]
      _none -> []
    end
  end

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  def entries(%{address: address}, _context) when is_binary(address) do
    with :ok <- Link.check(%{url: address}),
         {:ok, path} <- SafeFetch.download(String.trim(address), Crawl.fetch_options(@types)),
         {:ok, bytes} <- read(path),
         {:ok, items} <- parse(bytes) do
      {:ok,
       %{
         entries: Enum.flat_map(items, &entry(&1, address)),
         complete: false,
         failed: 0,
         refused: 0
       }}
    end
    |> Away.told()
  end

  def entries(_source, _context), do: {:error, gettext("The source names no address.")}

  # sobelow_skip ["Traversal.FileModule"]
  defp read(path) do
    case File.read(path) do
      {:ok, bytes} ->
        File.rm(path)
        {:ok, bytes}

      {:error, _posix} ->
        {:error, gettext("The feed could not be read.")}
    end
  end

  defp entry(item, address) do
    link = item[:link] && Crawl.normalize(item[:link], address)

    case item[:id] || link do
      key when is_binary(key) and key != "" -> [kept(item, key, link)]
      _no_key -> []
    end
  end

  defp kept(item, key, link) do
    text = String.slice(item[:content] || item[:summary] || "", 0, @max_text)
    title = (item[:title] || link || key) |> String.trim() |> String.slice(0, 200)

    %{
      key: String.slice(key, 0, 2000),
      title: title,
      hash: hash([title, link || "", text]),
      source: "feed",
      input: %{url: link, text: text, title: title}
    }
  end

  defp hash(parts),
    do: :sha256 |> :crypto.hash(Enum.join(parts, <<0>>)) |> Base.encode16(case: :lower)

  @doc """
  The entries of an RSS or Atom feed, at most 200, each `%{title:, link:, id:, content:, summary:}`
  as far as the feed says them, or the sentence that says why it is not read.

      iex> {:ok, [entry]} = MishkaAutomation.Knowledge.Source.Feed.parse(~s(<feed xmlns="http://www.w3.org/2005/Atom"><entry><id>1</id><title>Hello</title><link href="https://example.com/a"/></entry></feed>))
      iex> {entry.id, entry.title, entry.link}
      {"1", "Hello", "https://example.com/a"}
  """
  @spec parse(binary()) :: {:ok, [map()]} | {:error, String.t()}
  def parse(bytes) when is_binary(bytes) do
    head = bytes |> binary_part(0, min(byte_size(bytes), 1_000_000)) |> String.upcase()

    case String.contains?(head, "<!DOCTYPE") or String.contains?(head, "<!ENTITY") do
      true -> {:error, gettext("The feed declares entities of its own, so it is not read.")}
      false -> sax(bytes)
    end
  end

  defp sax(bytes) do
    options = [
      :disallow_entities,
      :skip_external_dtd,
      {:external_entities, :none},
      {:event_fun, &event/3},
      {:event_state, %{stack: [], item: nil, field: nil, buffer: [], items: []}}
    ]

    case :xmerl_sax_parser.stream(bytes, options) do
      {:ok, %{items: items}, _rest} -> {:ok, items |> Enum.reverse() |> Enum.take(@max_entries)}
      _error -> {:error, gettext("This is not an RSS or Atom feed.")}
    end
  end

  defp event({:startElement, _uri, name, _qname, attributes}, _location, state) do
    name = List.to_string(name)
    state = %{state | stack: [name | state.stack]}

    cond do
      name in @items and is_nil(state.item) and length(state.items) < @max_entries ->
        %{state | item: %{}}

      is_map(state.item) and is_nil(state.field) and Map.has_key?(@fields, name) ->
        started(state, Map.fetch!(@fields, name), attributes)

      true ->
        state
    end
  end

  defp event({:endElement, _uri, name, _qname}, _location, state) do
    name = List.to_string(name)
    state = %{state | stack: tl(state.stack)}

    cond do
      name in @items and is_map(state.item) and depth_of_field?(state) ->
        %{state | item: nil, field: nil, buffer: [], items: [state.item | state.items]}

      is_map(state.item) and is_tuple(state.field) and elem(state.field, 1) == length(state.stack) ->
        ended(state)

      true ->
        state
    end
  end

  defp event({:characters, chars}, _location, %{field: {_key, _depth}} = state),
    do: %{state | buffer: [chars | state.buffer]}

  defp event(_event, _location, state), do: state

  defp depth_of_field?(%{field: nil}), do: true
  defp depth_of_field?(_state), do: false

  # A field opens at its element's depth; Atom's `link` carries its address in `href`, and only
  # its `alternate` one (or one with no `rel`) is the entry's page.
  defp started(state, :link, attributes) do
    attributes =
      Map.new(attributes, fn {_uri, _prefix, name, value} -> {List.to_string(name), value} end)

    case attributes do
      %{"href" => href} = found ->
        case Map.get(found, "rel", ~c"alternate") do
          ~c"alternate" -> %{state | item: Map.put_new(state.item, :link, List.to_string(href))}
          _other -> state
        end

      _rss ->
        %{state | field: {:link, length(state.stack) - 1}, buffer: []}
    end
  end

  defp started(state, key, _attributes),
    do: %{state | field: {key, length(state.stack) - 1}, buffer: []}

  defp ended(%{field: {key, _depth}} = state) do
    text = state.buffer |> Enum.reverse() |> IO.chardata_to_string() |> String.trim()

    item =
      case text do
        "" -> state.item
        text -> Map.put_new(state.item, key, text)
      end

    %{state | item: item, field: nil, buffer: []}
  end
end
