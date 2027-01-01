# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Crawl do
  @moduledoc """
  The source `crawl` (#238): pages of a site, read again on the schedule of its
  `MishkaAutomation.KnowledgeSource` row. From the row's `address` it follows links as far as
  `depth` says: `:page` (only this page), `:near` (2 links deep) or `:site` (the whole site), and
  never more than 500 pages or 50 MB in one run.

    * It stays on its site: a link to another host is not followed unless the row's `other_sites`
      allows it (`www.` and the bare name are one site).
    * It obeys `robots.txt` (`MishkaAutomation.Knowledge.Source.Robots`), and a page's own
      `<meta name="robots">`: `noindex` keeps nothing of it, `nofollow` follows none of its links.
    * It paces itself: one page of a host at a time, at least `delay` milliseconds apart (1000 by
      default), or the site's `Crawl-delay` when it asks for more (at most 10 seconds).
    * Every page goes through the CMS's guarded way out, as a captured link does
      (`MishkaAutomation.Knowledge.Source.Link.options/1`: https only, nothing inside the
      network, each redirect checked, at most 5 MB a page).

  A page with text becomes one entry, keyed by its address and its text's hash, which the run
  captures (`MishkaAutomation.Knowledge.Sources`) through this module's `fetch/2`: the text was
  read once, by the crawl, and is not fetched again. A run that read every page it found without
  reaching a cap is `complete`, so a page it no longer finds is gone; a page nobody answered for
  (`MishkaAutomation.Knowledge.Source.Away`) is not gone, so that run is not.

      config :mishka_automation, MishkaAutomation.Knowledge.Source.Crawl,
        delay: 1_000, max_pages: 500, max_bytes: 50_000_000

  ## Telemetry

  `[:mishka_cms, :automation_knowledge, :source, :refused]` for each address it did not read,
  `%{count: 1}` with `site_id`, `source: "crawl"` and `reason` (`:robots`, `:other_site`,
  `:noindex`); never the address. SafeFetch's own span covers each page.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "crawl",
    label: "A site to crawl",
    summary: "Pages of a site, read again on a schedule.",
    mode: :capture,
    kind: :web_page

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.{Capture, Parser}
  alias MishkaAutomation.Knowledge.Source.{Away, Link, Robots}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Runtime.SafeFetch

  @refused [:mishka_cms, :automation_knowledge, :source, :refused]
  @defaults [delay: 1_000, max_pages: 500, max_bytes: 50_000_000]
  @depths %{page: 0, near: 2, site: :infinity}
  @skipped ~w(.png .jpg .jpeg .gif .webp .svg .ico .zip .gz .tar .mp3 .mp4 .mov .avi .woff .woff2 .ttf .css .js .exe .dmg)

  @doc "The moment a crawl or a feed did not read an address (see the moduledoc)."
  @spec refused_event() :: [atom()]
  def refused_event, do: @refused

  @impl true
  def check_source(%{address: address}) when is_binary(address),
    do: Link.check(%{url: address})

  def check_source(_source), do: Link.check(%{})

  @impl true
  def check(%{text: text}) when is_binary(text) and text != "", do: :ok
  def check(_input), do: {:error, gettext("There is no text to keep in it.")}

  @impl true
  def fetch(%{text: text} = input, _context) do
    url = input[:url] || ""

    {:ok,
     %{
       title: input[:title],
       text: text,
       format: :markdown,
       source: url |> String.replace_prefix("https://", "") |> String.slice(0, 300),
       tags: host_tag(url)
     }}
  end

  defp host_tag(url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> [String.replace_prefix(host, "www.", "")]
      _none -> []
    end
  end

  @impl true
  def entries(%{address: address} = source, context) when is_binary(address) do
    with {:ok, start} <- address(address) do
      walk = %{
        start: start,
        depth: Map.get(@depths, source.depth || :near, 2),
        other_sites: source.other_sites == true,
        site_id: context[:site_id],
        most_bytes: SiteLimits.page_bytes(context[:site_id]),
        options: options()
      }

      %{
        queue: :queue.from_list([{start, 0}]),
        seen: MapSet.new([start]),
        entries: [],
        bytes: 0,
        pages: 0,
        failed: 0,
        refused: 0,
        robots: %{},
        last: %{},
        complete: true,
        failure: nil
      }
      |> crawl(walk)
      |> answered()
    end
  end

  def entries(_source, _context), do: {:error, gettext("The source names no address.")}

  defp answered(%{failure: sentence}) when is_binary(sentence), do: Away.told({:error, sentence})

  defp answered(state),
    do:
      {:ok,
       %{
         entries: Enum.reverse(state.entries),
         complete: state.complete,
         failed: state.failed,
         refused: state.refused
       }}

  defp crawl(%{failure: sentence} = state, _walk) when is_binary(sentence), do: state

  defp crawl(state, walk) do
    full? = state.pages >= walk.options[:max_pages] or state.bytes >= walk.options[:max_bytes]

    case {:queue.out(state.queue), full?} do
      {{:empty, _queue}, _full?} ->
        state

      {_next, true} ->
        %{state | complete: false}

      {{{:value, {url, level}}, queue}, false} ->
        %{state | queue: queue}
        |> page(url, level, walk)
        |> crawl(walk)
    end
  end

  defp page(state, url, level, walk) do
    %URI{host: host} = uri = URI.parse(url)

    case robots(state, host) do
      {state, {:ok, rules}} -> page(state, uri, url, level, rules, walk)
      {state, {:error, sentence}} -> unread(state, url == walk.start, sentence)
    end
  end

  defp page(state, uri, url, level, {rules, delay}, walk) do
    case Robots.allowed?(rules, path(uri)) do
      false ->
        refused(walk, :robots)

        case url == walk.start do
          true -> %{state | failure: robots_sentence()}
          false -> bump(state, :refused)
        end

      true ->
        state
        |> paced(uri.host, delay, walk.options)
        |> read(url, level, walk)
    end
  end

  defp robots_sentence, do: gettext("The site's robots.txt does not allow this page to be read.")

  defp robots(%{robots: kept} = state, host) do
    case Map.fetch(kept, host) do
      {:ok, rules} ->
        {state, rules}

      :error ->
        rules = Robots.fetch(host, fetch_options())
        {%{state | robots: Map.put(kept, host, rules)}, rules}
    end
  end

  defp paced(%{last: last} = state, host, delay, options) do
    least = max(options[:delay], (delay || 0) * 1000)

    case Map.fetch(last, host) do
      {:ok, at} -> wait(least - (System.monotonic_time(:millisecond) - at))
      :error -> :ok
    end

    %{state | last: Map.put(last, host, System.monotonic_time(:millisecond))}
  end

  defp wait(ms) when ms > 0, do: Process.sleep(ms)
  defp wait(_ms), do: :ok

  # sobelow_skip ["Traversal.FileModule"]
  defp read(state, url, level, walk) do
    with {:ok, path} <- SafeFetch.download(url, fetch_options()),
         {:ok, bytes} <- File.read(path) do
      File.rm(path)

      %{state | bytes: state.bytes + byte_size(bytes), pages: state.pages + 1}
      |> kept(url, bytes, level, walk)
    else
      {:error, reason} -> unread(state, url == walk.start, reason)
    end
  end

  defp unread(state, true, sentence) when is_binary(sentence), do: %{state | failure: sentence}
  defp unread(state, true, _posix), do: %{state | failure: gettext("The page could not be read.")}

  defp unread(state, false, reason) do
    case Away.told({:error, reason}) do
      {:away, _sentence} -> bump(%{state | complete: false}, :failed)
      _no -> bump(state, :failed)
    end
  end

  # A page that only sends its reader on is no entry: where it points is one more page to read, held to
  # the crawl's own rules like a link on the page.
  defp kept(state, url, bytes, level, walk) do
    case Link.sent_to(bytes, url, walk.most_bytes) do
      nil -> page_kept(state, url, bytes, level, walk)
      next -> state |> queued(next, url, level, walk) |> started(url, next, walk)
    end
  end

  defp started(state, url, next, %{start: url} = walk) do
    case walk.other_sites or same_site?(next, url) do
      true ->
        state

      false ->
        %{
          state
          | failure:
              gettext(
                "The page sends its reader on to another site, {$address}. Add that address instead.",
                address: String.slice(next, 0, 200)
              )
        }
    end
  end

  defp started(state, _url, _next, _walk), do: state

  defp page_kept(state, url, bytes, level, walk) do
    type = Link.media_type(bytes)

    case type == "text/html" && Html.document(bytes, most_bytes: walk.most_bytes) do
      false -> entry(state, url, type, bytes, walk)
      {:ok, page} -> html_kept(state, url, bytes, page, level, walk)
      {:error, sentence} -> unread(state, url == walk.start, sentence)
    end
  end

  defp html_kept(state, url, bytes, page, level, walk) do
    {index?, follow?} = meta_robots(page)

    state =
      case follow? and below?(level, walk.depth) do
        true -> page |> links() |> Enum.reduce(state, &queued(&2, &1, url, level + 1, walk))
        false -> state
      end

    case index? do
      true ->
        entry(state, url, "text/html", bytes, walk)

      false ->
        refused(walk, :noindex)
        bump(state, :refused)
    end
  end

  defp below?(_level, :infinity), do: true
  defp below?(level, depth), do: level < depth

  defp queued(state, href, base, level, walk) do
    case normalize(href, base) do
      nil ->
        state

      url ->
        cond do
          MapSet.member?(state.seen, url) ->
            state

          not walk.other_sites and not same_site?(url, walk.start) ->
            refused(walk, :other_site)
            %{state | seen: MapSet.put(state.seen, url), refused: state.refused + 1}

          true ->
            %{
              state
              | seen: MapSet.put(state.seen, url),
                queue: :queue.in({url, level}, state.queue)
            }
        end
    end
  end

  defp entry(state, url, type, bytes, walk) do
    with {:ok, parsed} <-
           type
           |> Parser.for_media_type()
           |> Parser.parse(bytes, Map.take(walk, [:most_bytes])),
         text when text != "" <- text(parsed) do
      title = String.slice(parsed[:title] || page_name(url), 0, 200)

      kept = %{
        key: url,
        title: title,
        hash: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower),
        source: "crawl",
        input: %{url: url, text: text, title: title}
      }

      %{state | entries: [kept | state.entries]}
    else
      _nothing -> state
    end
  end

  defp text(%{blocks: blocks}), do: blocks |> Capture.markdown() |> String.trim() |> cut()
  defp cut(text), do: String.slice(text, 0, 200_000)

  defp page_name(url) do
    case URI.parse(url) do
      %URI{path: path, host: host} when path in [nil, "", "/"] ->
        host

      %URI{path: path} ->
        path |> Path.basename() |> Path.rootname() |> String.replace(~r/[-_]+/u, " ")
    end
  end

  defp meta_robots(page) do
    words =
      page
      |> LazyHTML.query(~s(meta[name="robots" i]))
      |> LazyHTML.attribute("content")
      |> Enum.flat_map(&String.split(String.downcase(&1), ~r/[\s,]+/u, trim: true))

    {"noindex" not in words and "none" not in words,
     "nofollow" not in words and "none" not in words}
  end

  defp links(page), do: page |> LazyHTML.query("a[href]") |> LazyHTML.attribute("href")

  defp bump(state, key), do: Map.update!(state, key, &(&1 + 1))

  defp refused(walk, reason),
    do:
      :telemetry.execute(@refused, %{count: 1}, %{
        site_id: walk.site_id,
        source: "crawl",
        reason: reason
      })

  defp path(%URI{path: path, query: query}),
    do: (path || "/") <> if(query, do: "?" <> query, else: "")

  @doc """
  An address a crawl may read: `https`, a host, no fragment, the host in lower case and an empty
  path as `/`; nil for anything else (`mailto:`, `javascript:`, a picture, a stylesheet).

      iex> MishkaAutomation.Knowledge.Source.Crawl.normalize("https://Docs.Example.com#top", nil)
      "https://docs.example.com/"
      iex> MishkaAutomation.Knowledge.Source.Crawl.normalize("../guide?x=1", "https://docs.example.com/a/b")
      "https://docs.example.com/guide?x=1"
      iex> MishkaAutomation.Knowledge.Source.Crawl.normalize("mailto:a@example.com", "https://docs.example.com/")
      nil
  """
  @spec normalize(String.t(), String.t() | nil) :: String.t() | nil
  def normalize(href, base) when is_binary(href) do
    href = String.trim(href)

    uri =
      case base do
        nil -> URI.parse(href)
        base -> URI.merge(base, href)
      end

    case uri do
      %URI{scheme: "https", host: host, userinfo: nil} = uri
      when is_binary(host) and host != "" ->
        uri = %URI{uri | fragment: nil, host: String.downcase(host), port: port(uri.port)}
        uri = %URI{uri | path: if(uri.path in [nil, ""], do: "/", else: uri.path)}
        if skipped?(uri.path), do: nil, else: URI.to_string(uri)

      _other ->
        nil
    end
  rescue
    URI.Error -> nil
  end

  def normalize(_href, _base), do: nil

  defp port(443), do: nil
  defp port(port), do: port

  defp skipped?(path), do: String.downcase(Path.extname(path)) in @skipped

  @doc """
  Whether `url` is on the same site as `start`: one host, `www.` and the bare name alike.

      iex> MishkaAutomation.Knowledge.Source.Crawl.same_site?("https://www.example.com/a", "https://example.com/")
      true
      iex> MishkaAutomation.Knowledge.Source.Crawl.same_site?("https://evil.example.org/", "https://example.com/")
      false
  """
  @spec same_site?(String.t(), String.t()) :: boolean()
  def same_site?(url, start), do: site(url) == site(start)

  defp site(url),
    do:
      url |> URI.parse() |> Map.get(:host, "") |> to_string() |> String.replace_prefix("www.", "")

  defp address(address) do
    case normalize(address, nil) do
      nil -> {:error, gettext("A link starts with https:// and names a site.")}
      url -> {:ok, url}
    end
  end

  defp options do
    own = Application.get_env(:mishka_automation, __MODULE__, [])
    Keyword.merge(@defaults, own)
  end

  @doc """
  The options a crawl or a feed fetches with: a captured link's
  (`MishkaAutomation.Knowledge.Source.Link.options/1`), with the crawler's own `User-agent`
  (`MishkaAutomation.Knowledge.Source.Robots.agent/0`) and the media types it reads.
  """
  @spec fetch_options([String.t()]) :: keyword()
  def fetch_options(
        types \\ ["text/html", "application/xhtml+xml", "text/plain", "text/markdown"]
      ) do
    agent = {"user-agent", Robots.agent()}

    [content_types: types]
    |> Link.options()
    |> Keyword.update(:req_options, [headers: [agent]], fn own ->
      Keyword.update(own, :headers, [agent], &[agent | &1])
    end)
  end
end
