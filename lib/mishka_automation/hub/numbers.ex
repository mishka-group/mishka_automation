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

  `usual_ms` is the average time of today's calls that were timed, nil with none. The day is the site's
  (`MishkaAutomation.SiteClock`), the Global clock's for every site at once.

  ## Every site at once

  In place of a site's id, `of/3`, `by_group/3`, `calls_today/5` and `inside/3` take a master
  (`%{site_id: nil}`, a master on All sites): the same query then runs once over every site's rows
  (`HubCall`'s and `HubClient`'s `:master_numbers`, held to a master by the core's
  `TenantContext`), never a query a site, and the open MCPs' unwritten minute of every active site
  is added from memory. A scope of nil has nothing to count.

  The numbers are calls, not rows: an open MCP writes one row a minute with its counts
  (`MishkaAutomation.Hub.OpenLog`), so each row is summed by the calls it stands for
  (`MishkaAutomation.HubCall`'s `calls`, `answered_calls`, `refused_calls`), and the open MCPs'
  minute not written yet is added from memory (`OpenLog.unwritten/2`, no query) to a site's
  numbers and to each open MCP's; a refused row of an open MCP is one call, and the minute's row
  leaves it out of its own count.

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
  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Hub.{Lists, OpenLog}
  alias MishkaAutomation.{HubCall, HubClient, Workflow}
  alias MishkaAutomation.Resources.Changes.HubOpenIndex
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Tools.Use
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @nobody_on %{keys: 0, agents: 0, last_used_at: nil, calls: 0}

  @typedoc "Where the numbers are counted: one site's id, or a master for every site at once."
  @type scope :: String.t() | %{required(:site_id) => nil, optional(atom()) => term()} | nil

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
          failed: non_neg_integer(),
          usual_ms: non_neg_integer() | nil,
          bars: [non_neg_integer()],
          first_hour: DateTime.t()
        }

  @doc """
  Where `actor`'s numbers on `site_id` are counted: the site, or the actor itself for a master on
  All sites (`site_id` nil), so every site is counted at once. Nil for anyone else with no site.
  """
  @spec scope(map() | nil, String.t() | nil) :: scope()
  def scope(_actor, site_id) when is_binary(site_id), do: site_id
  def scope(%{site_id: nil} = master, nil), do: master
  def scope(_actor, nil), do: nil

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
      failed: 0,
      usual_ms: nil,
      bars: List.duplicate(0, 24),
      first_hour: first_hour(now)
    }

  @doc """
  The numbers of `site_id`'s calls, of one `tool:`, of `tools:` (an inside server's, by name), of
  one `client_id:` or of one outside server's tools (`server:` its prefix) when given. `failed` and
  the bars are of the last 24 hours, the rest of today. One query.
  """
  @spec of(scope(), keyword(), DateTime.t()) :: {:ok, numbers()} | {:error, term()}
  def of(scope, by \\ [], now \\ DateTime.utc_now())
  def of(nil, _by, now), do: {:ok, none(now)}

  def of(scope, by, now) do
    today = SiteClock.day_start(scope, now)
    first = first_hour(now)
    from = if DateTime.before?(first, today), do: first, else: today

    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(inserted_at >= ^from)
    |> narrowed(by)
    |> Ash.aggregate(aggregates(today, first), opts(scope))
    |> case do
      {:ok, counts} -> {:ok, counts |> numbers(first) |> with_unwritten(scope, by, today)}
      {:error, error} -> {:error, error}
    end
  end

  # A site's rows on its tenant; a master's every site's rows, through the read held to masters.
  defp scoped(resource, site_id) when is_binary(site_id), do: Ash.Query.new(resource)

  defp scoped(resource, master),
    do: Ash.Query.for_read(resource, :master_numbers, %{}, actor: master, authorize?: false)

  defp opts(site_id) when is_binary(site_id), do: [tenant: site_id, authorize?: false]
  defp opts(master), do: [actor: master, authorize?: false]

  # The site's open MCPs' calls of the minute not written yet, from memory (no query).
  # They are of the last minute or two, so they go on the last bar (this hour).
  defp with_unwritten(numbers, scope, [], today) do
    counts = scope |> open_mcps() |> Map.values() |> List.flatten() |> unwritten(today)
    calls = calls_of(counts)

    %{
      numbers
      | calls: numbers.calls + calls,
        answered: numbers.answered + counts.ok,
        refused: numbers.refused + calls - counts.ok,
        bars: List.update_at(numbers.bars, -1, &(&1 + calls))
    }
  end

  defp with_unwritten(numbers, _scope, _by, _today), do: numbers

  # The open MCPs of a site, or of every active site for a master, key to their ids, from the
  # settings memory.
  defp open_mcps(site_id) when is_binary(site_id) do
    for {key, %{"id" => id}} <- Settings.get_own(HubOpenIndex.key(), %{}, site_id) || %{},
        into: %{},
        do: {key, [id]}
  end

  defp open_mcps(_master) do
    SiteState.get_active_sites()
    |> Enum.map(&open_mcps(&1.id))
    |> Enum.reduce(%{}, &Map.merge(&2, &1, fn _key, ids, more -> ids ++ more end))
  end

  defp unwritten(mcp_ids, today) do
    Enum.reduce(mcp_ids, %{ok: 0, refused: 0, failed: 0, slowed: 0, written: 0}, fn id, sum ->
      Map.merge(sum, OpenLog.unwritten(id, today), fn _outcome, a, b -> a + b end)
    end)
  end

  # The calls not written as rows yet: those already a refused row of their own count there.
  defp calls_of(counts),
    do: counts.ok + counts.refused + counts.failed + counts.slowed - counts.written

  defp narrowed(query, tool: tool), do: Ash.Query.filter(query, tool == ^tool)
  defp narrowed(query, tools: names), do: Ash.Query.filter(query, tool in ^names)
  defp narrowed(query, client_id: id), do: Ash.Query.filter(query, client_id == ^id)

  defp narrowed(query, server: prefix) do
    tools = "outside:" <> prefix <> ":"
    Ash.Query.filter(query, contains(tool, ^tools))
  end

  defp narrowed(query, _all), do: query

  defp aggregates(today, first) do
    of_today = Ash.Query.filter(HubCall, inserted_at >= ^today)

    [
      {:calls, :sum, field: :calls, query: of_today},
      {:answered, :sum, field: :answered_calls, query: of_today},
      {:asked, :count, query: Ash.Query.filter(of_today, not is_nil(card_id))},
      {:refused, :sum, field: :refused_calls, query: of_today},
      {:failed, :count,
       query: Ash.Query.filter(HubCall, inserted_at >= ^first and outcome == :failed)},
      {:usual_ms, :avg, field: :ms, query: Ash.Query.filter(of_today, not is_nil(ms))}
    ] ++ for(hour <- 0..23, do: bar(first, hour))
  end

  defp bar(first, hour) do
    from = DateTime.add(first, hour, :hour)
    to = DateTime.add(from, 1, :hour)

    {{:hour, hour}, :sum,
     field: :calls, query: Ash.Query.filter(HubCall, inserted_at >= ^from and inserted_at < ^to)}
  end

  defp numbers(counts, first),
    do: %{
      first_hour: first,
      calls: counts[:calls] || 0,
      answered: counts[:answered] || 0,
      asked: counts[:asked] || 0,
      refused: counts[:refused] || 0,
      failed: counts[:failed] || 0,
      usual_ms: Reads.whole(counts[:usual_ms]),
      bars: for(hour <- 0..23, do: Map.get(counts, {:hour, hour}) || 0)
    }

  @typedoc "What one tool group draws: its live keys and sign-ins, the people on them, its calls today."
  @type group_numbers :: %{
          keys: non_neg_integer(),
          people: non_neg_integer(),
          calls: non_neg_integer()
        }

  @doc """
  The numbers of each tool group of `site_id` whose key is in `keys`, by key: its live keys and
  sign-ins (not revoked, not ended, and their person still on its list when it has one), the people
  they act as, and its calls today. Every key is in the answer, with zeros when nothing used it. Two
  queries for every key at once, with those of `MishkaAutomation.Hub.Lists.off/1` for the clients on
  MCPs a site made; none with no key. A master in place of the site counts every site's (see the moduledoc).
  """
  @spec by_group(scope(), [String.t()], DateTime.t()) ::
          {:ok, %{String.t() => group_numbers()}} | {:error, term()}
  def by_group(scope, keys, now \\ DateTime.utc_now())
  def by_group(nil, _keys, _now), do: {:ok, %{}}
  def by_group(_scope, [], _now), do: {:ok, %{}}

  def by_group(scope, keys, now) do
    keys = Enum.uniq(keys)

    with {:ok, clients} <- live_clients(scope, keys, now),
         {:ok, calls} <- calls_by_group(scope, keys, now) do
      by_key = Enum.group_by(clients, & &1.group, & &1.user_id)
      open = open_mcps(scope)
      today = SiteClock.day_start(scope, now)

      {:ok,
       Map.new(keys, fn key ->
         users = Map.get(by_key, key, [])

         {key,
          %{
            keys: length(users),
            people: users |> MapSet.new() |> MapSet.size(),
            calls: (calls[{:calls, key}] || 0) + open_unwritten(open, key, today)
          }}
       end)}
    end
  end

  @doc """
  Today's calls of `site_id` on the group `key` (nil for every group; `{:client, id}`
  for one client's), by each of `values` of `field`: by
  `:tool` (an MCP's Tools tab) or by `:user_id` (its People tab), every value in the answer, 0 with
  none. The rows written count: an open MCP's minute not written yet is not split by tool. One
  aggregate for every value at once; none with no scope or no value. A master in place of the
  site counts every site's.

      Hub.Numbers.calls_today(site.id, "content", :tool, ["blog:blog_post:read"])
      #=> {:ok, %{"blog:blog_post:read" => 3}}
  """
  @spec calls_today(
          scope(),
          String.t() | {:client, String.t()} | nil,
          :tool | :user_id,
          [String.t()],
          DateTime.t()
        ) ::
          {:ok, %{String.t() => non_neg_integer()}} | {:error, term()}
  def calls_today(scope, key, field, values, now \\ DateTime.utc_now())
  def calls_today(nil, _key, _field, _values, _now), do: {:ok, %{}}
  def calls_today(_scope, _key, _field, [], _now), do: {:ok, %{}}

  def calls_today(scope, key, field, values, now) when field in [:tool, :user_id] do
    values = Enum.uniq(values)
    today = SiteClock.day_start(scope, now)

    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(inserted_at >= ^today)
    |> on_group(key)
    |> Ash.aggregate(
      for(value <- values, do: {{:calls, value}, :sum, field: :calls, query: by(field, value)}),
      opts(scope)
    )
    |> case do
      {:ok, sums} -> {:ok, Map.new(values, &{&1, sums[{:calls, &1}] || 0})}
      {:error, error} -> {:error, error}
    end
  end

  defp on_group(query, nil), do: query
  defp on_group(query, {:client, id}), do: Ash.Query.filter(query, client_id == ^id)
  defp on_group(query, key), do: Ash.Query.filter(query, group == ^key)

  @doc """
  The names of the tools the client `id` called today, by name, however the calls
  ended. One query.
  """
  @spec tools_today(scope(), String.t(), DateTime.t()) ::
          {:ok, [String.t()]} | {:error, term()}
  def tools_today(scope, id, now \\ DateTime.utc_now())
  def tools_today(nil, _id, _now), do: {:ok, []}

  def tools_today(scope, id, now) do
    today = SiteClock.day_start(scope, now)

    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(inserted_at >= ^today)
    |> on_group({:client, id})
    |> Ash.Query.distinct(:tool)
    |> Ash.Query.sort(:tool)
    |> Ash.Query.select([:tool])
    |> Ash.read(opts(scope))
    |> case do
      {:ok, calls} -> {:ok, Enum.map(calls, & &1.tool)}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  What each person has on each MCP of `pairs` (`{key, user_id}`, the MCP by its key) on `site_id`:
  their live keys and agent sign-ins there (not revoked, not ended), when they last used it, with
  a key that is over by now too, and their calls there today, as `%{{key, user_id} =>
  %{keys:, agents:, last_used_at:, calls:}}`, every pair answered. Two reads, whatever the count:
  the clients of the pairs' people on the pairs' MCPs, and one aggregate of the calls with a sum
  for each pair. One MCP's People tab asks it for its list
  (`MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers`),
  a person's page for their MCPs (`MishkaAutomation.Resources.Calculations.HubMcpPersonOn`).

      Hub.Numbers.person_on(site.id, [{"shop", ava.id}, {"support", ava.id}])
      #=> {:ok, %{{"shop", ava_id} => %{keys: 1, agents: 0, last_used_at: ~U[...], calls: 14}, ...}}
  """
  @spec person_on(String.t() | nil, [{String.t(), String.t()}], DateTime.t()) ::
          {:ok, %{{String.t(), String.t()} => map()}} | {:error, term()}
  def person_on(site_id, pairs, now \\ DateTime.utc_now())
  def person_on(nil, pairs, _now), do: {:ok, Map.new(pairs, &{&1, @nobody_on})}
  def person_on(_site_id, [], _now), do: {:ok, %{}}

  def person_on(site_id, pairs, now) do
    pairs = Enum.uniq(pairs)
    {keys, users} = pairs |> Enum.unzip() |> then(fn {k, u} -> {Enum.uniq(k), Enum.uniq(u)} end)

    with {:ok, clients} <- clients_of(site_id, keys, users),
         {:ok, calls} <- calls_of(site_id, pairs, SiteClock.day_start(site_id, now)) do
      clients = Enum.group_by(clients, &{&1.group, &1.user_id})

      {:ok,
       Map.new(pairs, fn pair ->
         mine = Map.get(clients, pair, [])

         {agents, keys} =
           mine |> Enum.filter(&live?(&1, now)) |> Enum.split_with(&(&1.kind != :key))

         {pair,
          %{
            keys: length(keys),
            agents: length(agents),
            last_used_at:
              mine |> Enum.map(& &1.last_used_at) |> Enum.reject(&is_nil/1) |> latest(),
            calls: Map.get(calls, pair, 0)
          }}
       end)}
    end
  end

  defp live?(%{revoked_at: revoked_at, ends_at: ends_at}, now),
    do: is_nil(revoked_at) and DateTime.after?(ends_at, now)

  defp clients_of(site_id, keys, users),
    do:
      HubClient
      |> Ash.Query.filter(group in ^keys and user_id in ^users)
      |> Ash.Query.select([:group, :user_id, :kind, :last_used_at, :revoked_at, :ends_at])
      |> Ash.read(tenant: site_id, authorize?: false)

  defp calls_of(site_id, pairs, today) do
    pairs
    |> Enum.with_index()
    |> Enum.map(fn {{key, user_id}, index} ->
      {{:calls, index}, :sum,
       field: :calls, query: Ash.Query.filter(HubCall, group == ^key and user_id == ^user_id)}
    end)
    |> then(
      &(HubCall
        |> Ash.Query.filter(inserted_at >= ^today)
        |> Ash.aggregate(&1, tenant: site_id, authorize?: false))
    )
    |> case do
      {:ok, sums} ->
        {:ok,
         pairs |> Enum.with_index() |> Map.new(fn {pair, i} -> {pair, sums[{:calls, i}] || 0} end)}

      {:error, error} ->
        {:error, error}
    end
  end

  defp latest([]), do: nil
  defp latest(times), do: Enum.max(times, DateTime)

  @doc """
  The steps of `site_id`'s workflows (archived ones left out) that call a tool of each outside
  server whose prefix is in `prefixes` (`outside:<prefix>:<tool>`), and how many workflows hold
  them: what fails while that server does not answer. `%{prefix => %{steps:, workflows:}}`, every
  prefix asked answered. A published workflow counts the steps of its live version, the one that
  runs, whatever its draft holds since; one never published counts its draft, which only a try
  runs. One read of the workflows whose tools (draft and live version) name one of the servers,
  each with its live version's definition joined in the same query, the steps counted in memory
  (`MishkaAutomation.Tools.Use.tools_of/1`); nothing with no site or no prefix.
  """
  @spec server_steps(String.t() | nil, [String.t()]) ::
          {:ok, %{String.t() => %{steps: non_neg_integer(), workflows: non_neg_integer()}}}
          | {:error, term()}
  def server_steps(nil, _prefixes), do: {:ok, %{}}
  def server_steps(_site_id, []), do: {:ok, %{}}

  def server_steps(site_id, prefixes) when is_list(prefixes) do
    starts = Enum.map(prefixes, &("outside:" <> &1 <> ":"))

    Workflow
    |> Ash.Query.filter(
      state != :archived and
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS t, unnest(?::text[]) AS s WHERE starts_with(t, s))",
          tools,
          ^starts
        )
    )
    |> Ash.Query.select([:id, :draft])
    |> Ash.Query.calculate(:live_definition, :map, expr(live_version.definition))
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, workflows} ->
        {:ok,
         Map.new(Enum.zip(prefixes, starts), fn {prefix, start} ->
           {prefix, steps_of(workflows, start)}
         end)}

      {:error, error} ->
        {:error, error}
    end
  end

  defp steps_of(workflows, start) do
    steps = Enum.map(workflows, &(&1 |> running() |> server_steps_of(start)))
    %{steps: Enum.sum(steps), workflows: Enum.count(steps, &(&1 > 0))}
  end

  defp server_steps_of(%{"steps" => steps}, start) when is_list(steps),
    do:
      Enum.count(
        steps,
        &Enum.any?(Use.tools_of(&1), fn tool -> String.starts_with?(tool, start) end)
      )

  defp server_steps_of(_definition, _start), do: 0

  defp running(%{calculations: %{live_definition: %{} = live}}), do: live
  defp running(workflow), do: workflow.draft

  defp by(:tool, tool), do: Ash.Query.filter(HubCall, tool == ^tool)
  defp by(:user_id, user_id), do: Ash.Query.filter(HubCall, user_id == ^user_id)

  defp open_unwritten(open, key, today),
    do: open |> Map.get(key, []) |> unwritten(today) |> calls_of()

  defp live_clients(scope, keys, now) do
    HubClient
    |> scoped(scope)
    |> Ash.Query.filter(group in ^keys and is_nil(revoked_at) and ends_at > ^now)
    |> Ash.Query.select([:group, :user_id, :site_id, :revoked_at])
    |> Ash.read(opts(scope))
    |> case do
      {:ok, clients} -> {:ok, on_their_lists(clients)}
      {:error, error} -> {:error, error}
    end
  end

  # One whose person is off its MCP's list is refused there, so it is not live.
  defp on_their_lists(clients) do
    for {client, false} <- Enum.zip(clients, Lists.off(clients)), do: client
  end

  defp calls_by_group(scope, keys, now) do
    today = SiteClock.day_start(scope, now)

    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(inserted_at >= ^today and group in ^keys)
    |> Ash.aggregate(
      for(
        key <- keys,
        do: {{:calls, key}, :sum, field: :calls, query: Ash.Query.filter(HubCall, group == ^key)}
      ),
      opts(scope)
    )
  end

  @doc """
  The numbers of the last 24 hours of each inside server of `site_id`, by the key `owners` gives
  its tools (`%{"blog:blog_post:read" => :mishka_blog}`): a server with no call is left out. One
  query, also for a master in place of the site (every site's calls). A scope of nil has nothing
  to count.
  """
  @spec inside(scope(), %{String.t() => term()}, DateTime.t()) ::
          {:ok, %{term() => server_numbers()}} | {:error, term()}
  def inside(scope, owners, now \\ DateTime.utc_now())
  def inside(nil, _owners, _now), do: {:ok, %{}}
  def inside(_scope, owners, _now) when map_size(owners) == 0, do: {:ok, %{}}

  def inside(scope, owners, now) do
    names = Map.keys(owners)

    with {:ok, calls} <- last_day(scope, now, &Ash.Query.filter(&1, tool in ^names)) do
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

  defp last_day(scope, now, narrow) do
    first = first_hour(now)

    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(inserted_at >= ^first)
    |> narrow.()
    |> Ash.Query.select([:tool, :inserted_at, :ms, :outcome])
    |> Ash.read(opts(scope))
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
