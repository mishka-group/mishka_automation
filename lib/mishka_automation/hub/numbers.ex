# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Numbers do
  @moduledoc """
  How much the MCP hub is used on one site, read from its call log (`MishkaAutomation.HubCall`)
  in one query: the calls today, how many were answered (`ok`), how many asked a person first,
  how many were refused or failed, and the calls in each of the last 24 hours. The shape is
  `MishkaAutomation.Tools.Use.numbers/3`'s, which counts a tool's hub calls with its steps' own.

      Hub.Numbers.of(site.id)                         #=> every call of the site
      Hub.Numbers.of(site.id, tool: "blog:blog_post:read")
      Hub.Numbers.of(site.id, client_id: client.id)
      Hub.Numbers.of(site.id, server: server.prefix)   #=> the calls of one outside server's tools

  `usual_ms` is the average time of today's calls that were timed, nil with none. The day is UTC. A site of nil (a master on All sites) has nothing to count.

  ## One read for every tool group

  The hub page's MCPs (#188) draw, for each tool group, its live keys and sign-ins, the people
  they act as and the calls today. `by_group/3` reads them for every group of a site in two
  queries, whatever the count of groups: the live clients' group and person, and one aggregate of
  today's calls with a count a group.

  ## One read for every server

  The hub page's Servers table draws, for each server, the calls of each of the last 24 hours and
  its usual wait. `inside/3` and `outside/3` read the calls of the last 24 hours of a site once, for
  every server, with the tool, the time, the milliseconds and the outcome only, and count each server's in
  memory: a call belongs to the server that owns its tool, so the query count never grows with the
  servers.
  """

  require Ash.Query

  alias MishkaAutomation.{HubCall, HubClient}

  @typedoc """
  What one server draws: its calls, how many of them failed (the tool answered an error), the
  calls of each of the last 24 hours, its usual wait.
  """
  @type server_numbers :: %{
          calls: non_neg_integer(),
          failed: non_neg_integer(),
          bars: [non_neg_integer()],
          first_hour: DateTime.t(),
          usual_ms: non_neg_integer() | nil
        }

  @type numbers :: %{
          calls: non_neg_integer(),
          answered: non_neg_integer(),
          asked: non_neg_integer(),
          refused: non_neg_integer(),
          usual_ms: non_neg_integer() | nil,
          bars: [non_neg_integer()],
          first_hour: DateTime.t()
        }

  @doc """
  The numbers of a hub nobody called, at `now`. `first_hour` in any numbers is the hour their first bar
  starts at, the read's own time less 23 hours, so a page draws the bars' start from the read.
  """
  @spec none(DateTime.t()) :: numbers()
  def none(now \\ DateTime.utc_now()),
    do: %{
      calls: 0,
      answered: 0,
      asked: 0,
      refused: 0,
      usual_ms: nil,
      bars: List.duplicate(0, 24),
      first_hour: first_hour(now)
    }

  @doc """
  The numbers of `site_id`'s calls, of one `tool:`, one `client_id:` or one outside server's
  tools (`server:` its prefix) when given. One query.
  """
  @spec of(String.t() | nil, keyword(), DateTime.t()) :: {:ok, numbers()} | {:error, term()}
  def of(site_id, by \\ [], now \\ DateTime.utc_now())
  def of(nil, _by, now), do: {:ok, none(now)}

  def of(site_id, by, now) do
    today = %{now | hour: 0, minute: 0, second: 0, microsecond: {0, 6}}
    first = first_hour(now)
    from = if DateTime.before?(first, today), do: first, else: today

    HubCall
    |> Ash.Query.filter(inserted_at >= ^from)
    |> narrowed(by)
    |> Ash.aggregate(aggregates(today, first), tenant: site_id, authorize?: false)
    |> case do
      {:ok, counts} -> {:ok, numbers(counts, first)}
      {:error, error} -> {:error, error}
    end
  end

  defp narrowed(query, tool: tool), do: Ash.Query.filter(query, tool == ^tool)
  defp narrowed(query, client_id: id), do: Ash.Query.filter(query, client_id == ^id)

  defp narrowed(query, server: prefix) do
    tools = "outside:" <> prefix <> ":"
    Ash.Query.filter(query, contains(tool, ^tools))
  end

  defp narrowed(query, _all), do: query

  defp aggregates(today, first) do
    of_today = Ash.Query.filter(HubCall, inserted_at >= ^today)

    [
      {:calls, :count, query: of_today},
      {:answered, :count, query: Ash.Query.filter(of_today, outcome == :ok)},
      {:asked, :count, query: Ash.Query.filter(of_today, not is_nil(card_id))},
      {:refused, :count, query: Ash.Query.filter(of_today, outcome in [:refused, :failed])},
      {:usual_ms, :avg, field: :ms, query: Ash.Query.filter(of_today, not is_nil(ms))}
    ] ++ for(hour <- 0..23, do: bar(first, hour))
  end

  defp bar(first, hour) do
    from = DateTime.add(first, hour, :hour)
    to = DateTime.add(from, 1, :hour)

    {{:hour, hour}, :count,
     query: Ash.Query.filter(HubCall, inserted_at >= ^from and inserted_at < ^to)}
  end

  defp numbers(counts, first),
    do: %{
      first_hour: first,
      calls: counts[:calls] || 0,
      answered: counts[:answered] || 0,
      asked: counts[:asked] || 0,
      refused: counts[:refused] || 0,
      usual_ms: usual(counts[:usual_ms]),
      bars: for(hour <- 0..23, do: Map.get(counts, {:hour, hour}) || 0)
    }

  defp usual(nil), do: nil
  defp usual(%Decimal{} = average), do: average |> Decimal.round(0) |> Decimal.to_integer()
  defp usual(average) when is_float(average), do: round(average)
  defp usual(average) when is_integer(average), do: average

  @typedoc "What one tool group draws: its live keys and sign-ins, the people on them, its calls today."
  @type group_numbers :: %{
          keys: non_neg_integer(),
          people: non_neg_integer(),
          calls: non_neg_integer()
        }

  @doc """
  The numbers of each tool group of `site_id` whose key is in `keys`, by key: its live keys and
  sign-ins (not revoked, not ended), the people they act as, and its calls today (the UTC day).
  Every key is in the answer, with zeros when nothing used it. Two queries for every key at once;
  none with no key or no site.
  """
  @spec by_group(String.t() | nil, [String.t()], DateTime.t()) ::
          {:ok, %{String.t() => group_numbers()}} | {:error, term()}
  def by_group(site_id, keys, now \\ DateTime.utc_now())
  def by_group(nil, keys, _now), do: {:ok, Map.new(keys, &{&1, none_of_group()})}
  def by_group(_site_id, [], _now), do: {:ok, %{}}

  def by_group(site_id, keys, now) do
    keys = Enum.uniq(keys)

    with {:ok, clients} <- live_clients(site_id, keys, now),
         {:ok, calls} <- calls_by_group(site_id, keys, now) do
      by_key = Enum.group_by(clients, & &1.group, & &1.user_id)

      {:ok,
       Map.new(keys, fn key ->
         users = Map.get(by_key, key, [])

         {key,
          %{
            keys: length(users),
            people: users |> Enum.uniq() |> length(),
            calls: calls[{:calls, key}] || 0
          }}
       end)}
    end
  end

  defp none_of_group, do: %{keys: 0, people: 0, calls: 0}

  defp live_clients(site_id, keys, now) do
    HubClient
    |> Ash.Query.filter(group in ^keys and is_nil(revoked_at) and ends_at > ^now)
    |> Ash.Query.select([:group, :user_id])
    |> Ash.read(tenant: site_id, authorize?: false)
  end

  defp calls_by_group(site_id, keys, now) do
    today = %{now | hour: 0, minute: 0, second: 0, microsecond: {0, 6}}

    HubCall
    |> Ash.Query.filter(inserted_at >= ^today and group in ^keys)
    |> Ash.aggregate(
      for(
        key <- keys,
        do: {{:calls, key}, :count, query: Ash.Query.filter(HubCall, group == ^key)}
      ),
      tenant: site_id,
      authorize?: false
    )
  end

  @doc """
  The numbers of the last 24 hours of each inside server of `site_id`, by the key `owners` gives
  its tools (`%{"blog:blog_post:read" => :mishka_blog}`): a server with no call is left out. One
  query. A site of nil has nothing to count.
  """
  @spec inside(String.t() | nil, %{String.t() => term()}, DateTime.t()) ::
          {:ok, %{term() => server_numbers()}} | {:error, term()}
  def inside(site_id, owners, now \\ DateTime.utc_now())
  def inside(nil, _owners, _now), do: {:ok, %{}}
  def inside(_site_id, owners, _now) when map_size(owners) == 0, do: {:ok, %{}}

  def inside(site_id, owners, now) do
    names = Map.keys(owners)

    with {:ok, calls} <- last_day(site_id, now, &Ash.Query.filter(&1, tool in ^names)) do
      {:ok, by_server(calls, now, &Map.get(owners, &1))}
    end
  end

  @doc """
  The numbers of the last 24 hours of each outside server of `site_id` named by its `prefixes`
  (the `outside:<prefix>:<tool>` of its tools): a server with no call is left out. One query.
  """
  @spec outside(String.t() | nil, [String.t()], DateTime.t()) ::
          {:ok, %{String.t() => server_numbers()}} | {:error, term()}
  def outside(site_id, prefixes, now \\ DateTime.utc_now())
  def outside(nil, _prefixes, _now), do: {:ok, %{}}
  def outside(_site_id, [], _now), do: {:ok, %{}}

  def outside(site_id, prefixes, now) do
    with {:ok, calls} <-
           last_day(site_id, now, &Ash.Query.filter(&1, contains(tool, ^"outside:"))) do
      {:ok, by_server(calls, now, &outside_prefix(&1, prefixes))}
    end
  end

  defp outside_prefix("outside:" <> rest, prefixes) do
    [prefix | _tool] = String.split(rest, ":", parts: 2)
    if prefix in prefixes, do: prefix
  end

  defp outside_prefix(_tool, _prefixes), do: nil

  defp last_day(site_id, now, narrow) do
    first = first_hour(now)

    HubCall
    |> Ash.Query.filter(inserted_at >= ^first)
    |> narrow.()
    |> Ash.Query.select([:tool, :inserted_at, :ms, :outcome])
    |> Ash.read(tenant: site_id, authorize?: false)
  end

  defp first_hour(now),
    do: %{now | minute: 0, second: 0, microsecond: {0, 6}} |> DateTime.add(-23, :hour)

  defp by_server(calls, now, owner) do
    first = first_hour(now)

    calls
    |> Enum.group_by(&owner.(&1.tool))
    |> Map.delete(nil)
    |> Map.new(fn {key, rows} -> {key, server_numbers(rows, first)} end)
  end

  defp server_numbers(rows, first) do
    bars = Enum.frequencies_by(rows, &div(DateTime.diff(&1.inserted_at, first), 3600))

    %{
      calls: length(rows),
      failed: Enum.count(rows, &(&1.outcome == :failed)),
      bars: for(hour <- 0..23, do: Map.get(bars, hour, 0)),
      first_hour: first,
      usual_ms: rows |> Enum.map(& &1.ms) |> Enum.reject(&is_nil/1) |> median()
    }
  end

  defp median([]), do: nil

  defp median(values) do
    sorted = Enum.sort(values)
    count = length(sorted)
    middle = div(count, 2)

    case rem(count, 2) do
      1 -> Enum.at(sorted, middle)
      0 -> round((Enum.at(sorted, middle - 1) + Enum.at(sorted, middle)) / 2)
    end
  end
end
