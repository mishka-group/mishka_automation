# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.Robots do
  @moduledoc """
  A site's `robots.txt`, read the way RFC 9309 says, for a crawl (`MishkaAutomation.Knowledge.Source.Crawl`):
  the rules of the group that names `MishkaAutomation` (any `User-agent` line its name starts
  with, case ignored), else of `*`; a path is allowed unless its longest matching rule is a
  `Disallow` (`*` matches any run of characters, a final `$` the end; an `Allow` wins a tie).
  `Crawl-delay`, which RFC 9309 leaves out but many sites still write, is kept to pace the crawl,
  at most 10 seconds.

  The file is fetched through the CMS's guarded way out (`MishkaCmsCore.Runtime.SafeFetch.check/2`
  and `request/2`): each redirect checked again, at most 5, at most 500 KB read. A file that
  answers 4xx allows everything; of a site whose file cannot be reached, or answers 5xx, nothing is
  read, as the RFC asks, and the crawl says so.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.SafeFetch

  @agent "mishkaautomation"
  @max_bytes 500_000
  @max_redirects 5
  @max_delay 10
  @redirects [301, 302, 303, 307, 308]

  @typedoc "The rules for this crawler, each `{allowed?, pattern}`, and its `Crawl-delay` in seconds."
  @type rules :: {[{boolean(), String.t()}], non_neg_integer() | nil}

  @doc "The name a crawl gives itself, in its `User-agent` header and in a site's groups."
  @spec agent() :: String.t()
  def agent, do: "MishkaAutomation-Knowledge/1.0 (+https://mishka.tools)"

  @doc """
  The rules of `text` for this crawler.

      iex> MishkaAutomation.Knowledge.Source.Robots.parse("User-agent: *\\nDisallow: /private\\nCrawl-delay: 2")
      {[{false, "/private"}], 2}
  """
  @spec parse(String.t()) :: rules()
  def parse(text) when is_binary(text) do
    groups =
      text
      |> String.split(~r/\R/u)
      |> Enum.map(&line/1)
      |> Enum.reject(&is_nil/1)
      |> grouped()

    case Enum.filter(groups, &ours?/1) do
      [] -> groups |> Enum.filter(&any?/1) |> merged()
      ours -> merged(ours)
    end
  end

  defp line(raw) do
    with [kept | _comment] <- String.split(raw, "#", parts: 2),
         [key, value] <- String.split(kept, ":", parts: 2) do
      {key |> String.trim() |> String.downcase(), String.trim(value)}
    else
      _other -> nil
    end
  end

  # Groups in the order they come: consecutive User-agent lines open one, the lines after them
  # are its rules, until the next User-agent after a rule.
  defp grouped(lines) do
    lines
    |> Enum.reduce({[], :rules}, fn
      {"user-agent", agent}, {[{agents, rules, delay} | rest], :agents} ->
        {[{[String.downcase(agent) | agents], rules, delay} | rest], :agents}

      {"user-agent", agent}, {groups, _last} ->
        {[{[String.downcase(agent)], [], nil} | groups], :agents}

      {key, value}, {[{agents, rules, delay} | rest], _last} when key in ["allow", "disallow"] ->
        {[{agents, [{key == "allow", value} | rules], delay} | rest], :rules}

      {"crawl-delay", value}, {[{agents, rules, _delay} | rest], _last} ->
        {[{agents, rules, seconds(value)} | rest], :rules}

      _line, {groups, last} ->
        {groups, last}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp seconds(value) do
    case Float.parse(value) do
      {number, _rest} when number >= 0 -> min(ceil(number), @max_delay)
      _bad -> nil
    end
  end

  defp ours?({agents, _rules, _delay}),
    do: Enum.any?(agents, &(&1 != "*" and &1 != "" and String.starts_with?(&1, @agent)))

  defp any?({agents, _rules, _delay}), do: "*" in agents

  defp merged(groups) do
    rules =
      groups
      |> Enum.flat_map(fn {_agents, rules, _delay} -> Enum.reverse(rules) end)
      |> Enum.reject(fn {_allowed?, pattern} -> pattern == "" end)

    {rules, groups |> Enum.map(&elem(&1, 2)) |> Enum.reject(&is_nil/1) |> Enum.max(fn -> nil end)}
  end

  @doc """
  Whether `rules` allow the path (with its query) of an address.

      iex> rules = [{false, "/docs/"}, {true, "/docs/public"}]
      iex> MishkaAutomation.Knowledge.Source.Robots.allowed?(rules, "/docs/public/a")
      true
      iex> MishkaAutomation.Knowledge.Source.Robots.allowed?(rules, "/docs/secret")
      false
  """
  @spec allowed?([{boolean(), String.t()}], String.t()) :: boolean()
  def allowed?(rules, path) do
    rules
    |> Enum.filter(fn {_allowed?, pattern} -> matches?(pattern, path) end)
    |> Enum.max_by(fn {allowed?, pattern} -> {String.length(pattern), allowed?} end, fn -> nil end)
    |> case do
      nil -> true
      {allowed?, _pattern} -> allowed?
    end
  end

  # Matched by hand, never by a regex built from the site's text: many `*` in one rule would have
  # the regex engine backtrack over every way to split the path.
  defp matches?(pattern, path) do
    {pattern, anchored?} =
      case String.ends_with?(pattern, "$") do
        true -> {String.slice(pattern, 0..-2//1), true}
        false -> {pattern, false}
      end

    [head | parts] = String.split(pattern, "*")

    String.starts_with?(path, head) and
      found?(parts, String.replace_prefix(path, head, ""), anchored?)
  end

  # Each part is taken at its first place after the one before: a `*` takes anything, so a later
  # place never matches what the first cannot.
  defp found?([], rest, anchored?), do: not anchored? or rest == ""
  defp found?([last], rest, true), do: String.ends_with?(rest, last)
  defp found?(["" | parts], rest, anchored?), do: found?(parts, rest, anchored?)

  defp found?([part | parts], rest, anchored?) do
    case :binary.match(rest, part) do
      {at, size} ->
        after_part = binary_part(rest, at + size, byte_size(rest) - at - size)
        found?(parts, after_part, anchored?)

      :nomatch ->
        false
    end
  end

  @doc """
  Reads the `robots.txt` of `host` through `SafeFetch` with `options` (the crawl's fetch options,
  `MishkaAutomation.Knowledge.Source.Link.options/1`) and answers its rules, none for a 4xx, or why the
  file could not be read.
  """
  @spec fetch(String.t(), keyword()) :: {:ok, rules()} | {:error, String.t()}
  def fetch(host, options) do
    case get("https://" <> host <> "/robots.txt", options, @max_redirects) do
      {:ok, 200, body} -> {:ok, parse(body)}
      {:ok, status, _body} when status in 400..499 -> {:ok, {[], nil}}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      _unreachable -> {:error, unread()}
    end
  end

  @doc "What a source says whose site's `robots.txt` nobody answered."
  @spec unread() :: String.t()
  def unread, do: gettext("The site's robots.txt could not be read.")

  defp get(url, options, hops) do
    with {:ok, target} <- SafeFetch.check(url, options),
         {:ok, response} <- SafeFetch.request(target, request_options(options)) do
      followed(response, url, options, hops)
    end
  end

  defp followed(%{status: status} = response, url, options, hops)
       when status in @redirects and hops > 0 do
    case Req.Response.get_header(response, "location") do
      [location | _rest] ->
        url |> URI.merge(location) |> URI.to_string() |> get(options, hops - 1)

      [] ->
        {:error, :redirect}
    end
  end

  defp followed(%{status: status} = response, _url, _options, _hops),
    do: {:ok, status, Req.Response.get_private(response, :robots, "")}

  defp request_options(options) do
    [
      method: :get,
      redirect: false,
      retry: false,
      decode_body: false,
      receive_timeout: 10_000,
      connect_options: [timeout: 10_000],
      headers: [{"user-agent", agent()}],
      into: &collect/2
    ]
    |> Keyword.merge(Keyword.get(options, :req_options, []))
  end

  defp collect({:data, data}, {request, response}) do
    body = Req.Response.get_private(response, :robots, "") <> data

    case byte_size(body) > @max_bytes do
      true -> {:halt, {request, response}}
      false -> {:cont, {request, Req.Response.put_private(response, :robots, body)}}
    end
  end
end
