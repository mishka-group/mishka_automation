# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Link do
  @moduledoc """
  The capturing source `link`: one web page, fetched once, so a later change of the page does
  not change the note. Its input is `%{url: url}`.

  The page is fetched through the CMS's one guarded way out, `MishkaCmsCore.Runtime.SafeFetch`:
  only `https`, never an address inside this network (the name is resolved once and the
  connection goes to the address that was checked, so a name that turns inward later reaches
  nothing), each redirect checked again before it is followed (at most 3), at most 5 MB,
  15 seconds in all, and only a web page, a text, a PDF or a feed. What it is read as comes from
  its bytes: a PDF, a web page, or a plain or Markdown text. A feed (RSS or Atom, as
  `MishkaAutomation.Knowledge.Source.Feed.parse/1` reads it) is not kept as one page: the fetch
  answers that it belongs under the sources that capture by themselves, with no second request.

  A page that sends its reader on by itself (`sent_to/2`: `<meta http-equiv="refresh">`, as a moved page
  of a static site is) is not the page that was asked for: the address it names is fetched instead,
  through `check/1` and `SafeFetch` like a link of its own, at most 3 times in a row. The note's source
  is the address that was read.

  Where the site offers the page as Markdown (`MishkaAutomation.Knowledge.Source.Offered`), that is what is kept, with the
  address of the page itself: it says the same without the menus around it. What its settings name (title, date) is the note's.

      config :mishka_automation, MishkaAutomation.Knowledge.Source.Link,
        fetch: [max_bytes: 5_000_000, timeout: 15_000, max_redirects: 3]

  `fetch` is handed to `SafeFetch.download/2` over these defaults (the suite names a `Req.Test`
  plug and a resolver there).

  `check/1` refuses what the fetch would before anything is kept, once the spaces around it are
  trimmed: an address with a space inside it ("A link cannot have spaces in it."), one that is not
  `https://` or names no site, one on `localhost` or a `*.localhost` name, and through
  `SafeFetch.check/2` (which connects to nothing) one
  whose host is, or resolves to, an address inside a private network ("The address points inside
  a private network."). A capture, a feed's or a crawl's source and the hub's
  `knowledge.add_source` all check through it as they are added; the fetch checks again.

  ## Telemetry

  SafeFetch's own: the span `[:mishka_cms, :safe_fetch, :download]` (`host`, `result`) and the
  moment `[:mishka_cms, :safe_fetch, :refused]` (`host`, `reason`), never the path.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "link",
    label: "Link",
    summary: "Keeps a web page, fetched once.",
    mode: :capture,
    kind: :web_page

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.Source.{Feed, Offered}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Runtime.SafeFetch

  @defaults [
    max_bytes: 5_000_000,
    timeout: 15_000,
    max_redirects: 3,
    content_types: [
      "text/*",
      "application/xhtml+xml",
      "application/pdf",
      "application/rss+xml",
      "application/atom+xml",
      "application/rdf+xml",
      "application/xml"
    ]
  ]

  # How often one page may send on to the next, how soon (in seconds) a page does that itself, and how
  # it says so: `0; url=https://example.com/new`.
  @sends 3
  @soon 5
  @refresh ~r/^\s*(\d{1,4})(?:\.\d*)?\s*[;,]\s*(?:url\s*=\s*)?["']?([^"'\s]+)/i

  @impl true
  def check(%{url: url}) when is_binary(url) do
    url = String.trim(url)

    with :ok <- spaceless(url),
         :ok <- shaped(url),
         {:ok, _target} <- SafeFetch.check(url, options()),
         do: :ok
  end

  def check(_input), do: refused()

  # Spaces around a link are trimmed; one inside it is said as such, not as a link that names no
  # site.
  defp spaceless(url) do
    case String.match?(url, ~r/\s/u) do
      true -> {:error, gettext("A link cannot have spaces in it.")}
      false -> :ok
    end
  end

  defp shaped(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https", host: host}} when is_binary(host) ->
        host |> String.downcase() |> String.trim_trailing(".") |> named()

      _other ->
        refused()
    end
  end

  # `localhost` and every `*.localhost` name this machine (RFC 6761), so they are refused as a
  # private address, not as a link that names no site.
  defp named("localhost"), do: inside()

  defp named(host) do
    cond do
      String.ends_with?(host, ".localhost") -> inside()
      String.contains?(host, [".", ":"]) -> :ok
      true -> refused()
    end
  end

  defp inside, do: {:error, dgettext("errors", "The address points inside a private network.")}

  defp refused, do: {:error, gettext("A link starts with https:// and names a site.")}

  @impl true
  def fetch(%{url: url}, context) do
    most = SiteLimits.page_bytes(context[:site_id])

    with {:ok, url, bytes} <- url |> String.trim() |> read(@sends, most),
         :ok <- not_a_feed(bytes) do
      uri = URI.parse(url)
      bytes = markdown(bytes, url, most)
      type = media_type(bytes)
      front = front(type, bytes)

      {:ok,
       %{
         title: front.title || page_name(uri),
         text: front.text,
         media_type: type,
         date: front.date,
         source: url |> String.replace_prefix("https://", "") |> String.slice(0, 300),
         tags: [String.replace_prefix(uri.host, "www.", "")]
       }}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _posix} -> {:error, gettext("The page could not be read.")}
    end
  end

  defp front("text/markdown", bytes) do
    case String.valid?(bytes) do
      true -> Offered.front(bytes)
      false -> %{title: nil, date: nil, text: bytes}
    end
  end

  defp front(_type, bytes), do: %{title: nil, date: nil, text: bytes}

  # The page's own Markdown in place of its HTML, where it names one or a list beside it does: also of a
  # page that is too large to be read itself.
  defp markdown(bytes, url, most) do
    with "text/html" <- media_type(bytes),
         address when is_binary(address) <- its_own(bytes, url, most) || beside(url),
         {:ok, offered} <- Offered.body(address, options()),
         "text/markdown" <- media_type(offered) do
      offered
    else
      _only_this -> bytes
    end
  end

  defp its_own(bytes, url, most) do
    case Html.document(bytes, most_bytes: most) do
      {:ok, page} -> Offered.named(page, url)
      {:error, _not_read} -> nil
    end
  end

  defp beside(url) do
    listed = Offered.list(url, options())
    listed |> Offered.pages([url]) |> Map.get(url)
  end

  defp read(url, sends, most) do
    with {:ok, bytes} <- url |> Offered.body(Offered.asking(options())),
         do: bytes |> sent_to(url, most) |> follow(url, bytes, sends, most)
  end

  defp follow(nil, url, bytes, _sends, _most), do: {:ok, url, bytes}

  defp follow(_next, _url, _bytes, 0, _most),
    do: {:error, gettext("The page sends its reader on too many times.")}

  defp follow(next, _url, _bytes, sends, most) do
    case check(%{url: next}) do
      :ok ->
        read(next, sends - 1, most)

      {:error, why} ->
        {:error,
         gettext("The page sends its reader on to {$address}. {$why}",
           address: String.slice(next, 0, 200),
           why: why
         )}
    end
  end

  @doc """
  The address a web page at `url` sends its reader on to by itself within #{@soon} seconds
  (`<meta http-equiv="refresh">` in its head), or nil: a page that only loads itself again sends
  nobody on, and neither does one over `most` bytes.

      iex> page = ~s(<html><head><meta http-equiv="refresh" content="0; url=/new"></head></html>)
      iex> MishkaAutomation.Knowledge.Source.Link.sent_to(page, "https://example.com/old")
      "https://example.com/new"
      iex> MishkaAutomation.Knowledge.Source.Link.sent_to("<html><body>Hi</body></html>", "https://example.com")
      nil
  """
  @spec sent_to(binary(), String.t(), pos_integer() | nil) :: String.t() | nil
  def sent_to(bytes, url, most \\ nil) do
    with "text/html" <- media_type(bytes),
         [content | _rest] <- refresh(bytes, most),
         [_all, seconds, target] when seconds != "" <- Regex.run(@refresh, content),
         true <- String.to_integer(seconds) <= @soon,
         {:ok, target} <- URI.new(target),
         next = url |> URI.merge(target) |> Map.put(:fragment, nil) |> URI.to_string(),
         true <- next != url |> URI.parse() |> Map.put(:fragment, nil) |> URI.to_string() do
      next
    else
      _stays -> nil
    end
  end

  defp refresh(bytes, most) do
    with {:ok, page} <- Html.document(bytes, most_bytes: most) do
      page
      |> LazyHTML.query(~s(head > meta[http-equiv="refresh" i]))
      |> LazyHTML.attribute("content")
    end
  end

  defp not_a_feed(bytes) do
    with "<" <> _rest <- String.trim_leading(bytes),
         {:ok, [_entry | _more]} <- Feed.parse(bytes) do
      {:error,
       gettext(
         "This address is a feed. Add it under Sources that capture by themselves to read its entries on a schedule."
       )}
    else
      _page -> :ok
    end
  end

  @doc """
  The options every page Knowledge fetches goes through `SafeFetch` with, a link's and a crawl's
  or a feed's alike: these defaults under `config :mishka_automation, Source.Link, fetch: [...]`,
  and `overrides` last.
  """
  @spec options(keyword()) :: keyword()
  def options(overrides \\ []) do
    own = :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:fetch, [])

    @defaults
    |> Keyword.merge(own)
    |> Keyword.merge(overrides)
  end

  @doc """
  What a page's bytes are read as: a PDF by its first bytes, a web page when its start names
  one, else a text (read as Markdown, which reads plain text the same). A look at the first bytes
  tells only the kind of a file: the page itself is read by `MishkaAutomation.Html`.

      iex> MishkaAutomation.Knowledge.Source.Link.media_type("<!DOCTYPE html><title>A</title>")
      "text/html"
      iex> MishkaAutomation.Knowledge.Source.Link.media_type("# Refunds")
      "text/markdown"
  """
  @spec media_type(binary()) :: String.t()
  def media_type("%PDF-" <> _rest), do: "application/pdf"

  def media_type(bytes) do
    start = bytes |> binary_part(0, min(byte_size(bytes), 2048)) |> String.downcase()

    case Enum.any?(["<!doctype html", "<html", "<head", "<body"], &String.contains?(start, &1)) do
      true -> "text/html"
      false -> "text/markdown"
    end
  end

  # The page's own title wins when its parser finds one; this is the last words of its path.
  defp page_name(%URI{host: host, path: path}) do
    case String.split(path || "", "/", trim: true) do
      [] ->
        host

      parts ->
        parts
        |> List.last()
        |> URI.decode()
        |> Path.rootname()
        |> String.replace(~r/[-_]+/u, " ")
        |> String.slice(0, 90)
    end
  end
end
