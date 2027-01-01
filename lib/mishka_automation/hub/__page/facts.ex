# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.Facts do
  @moduledoc """
  What the MCP hub page (#181) shows that is not a table: the facts of its address card, its tool
  groups, the servers behind it and Automation's own tools, each counted from the catalogue
  (`MishkaAutomation.Hub.Catalog`) and the call log, never typed.

      Facts.read(user, site_id, "https://example.com")
      #=> {:ok, %{address: "https://example.com/mcp/all", tools: 64, sources: 5, numbers: %{…}, …}}

  `read/3` is five queries: the day's numbers of the site (`MishkaAutomation.Hub.Numbers.of/1`), the
  last 24 hours of every inside server in one read (`MishkaAutomation.Hub.Numbers.inside/3`),
  one aggregate of the clients the reader may see (all, connected now, keys, agents), one read of
  the outside servers (a count on All sites) and the groups' read of them as the reader (none on
  All sites); the catalogue is in
  memory, from the installed extensions. `tools` and `sources` count what the Library counts
  (`MishkaAutomation.Hub.Catalog.count/1`): the tools the site offers
  (`MishkaAutomation.Hub.Catalog.on_site/2`: its extension on there, not turned off, not Never),
  the site's outside servers' among them, and only those the reader may read of
  (`MishkaAutomation.Hub.Catalog.seen_by/2`: a site user never counts a master's). A master on
  All sites (`site_id` nil) gets every site's numbers in the same queries
  (`MishkaAutomation.Hub.Numbers.scope/2`), and the tools at least one active site offers,
  together (in memory).

  ## Per site

    * Each inside server's row (`server_rows`) counts the tools the site offers and says how it
      stands there (`health`): `:off` when its extension is not installed or is switched off on
      the site, `:failing` when a call of its tools failed in the last 24 hours (`failed`, the
      tool answered an error; a refusal is the hub's own answer, not the server's), `:some_off`
      when the site turned some of its tools off or set them to Never (`off`), else `:healthy`.
    * A group's `tools` count the tools the site offers that it holds, as its own page and the
      key form count them (`MishkaAutomation.Hub.Catalog.held/2`); its `mode` is how the page's
      person would be handed them on this site (`MishkaAutomation.Hub.Catalog.for_each/2`,
      every group at once, one read of the outside servers); on All sites the tools some active
      site offers that it holds, as the server rows and its own page count them
      (`MishkaAutomation.Hub.Catalog.offered_on/2`).
    * `findable` is how many tools Try it finds: the tools of `all` the page's person may find
      read only, as Try it's caller is.

  ## How a group's tools are sent

  A group's `mode` is how an agent gets its tools, as `tools/list` would hand them to the person
  on the page: `:search` (the fixed tools of the door, `MishkaAutomation.HubDoor`, and the agent
  finds the rest) or `:full` (every tool listed), after the list budget
  (`MishkaAutomation.Hub.Protocol.Full.as_listed/3`); on All sites over every tool the group
  holds. The full groups add one read of the site's outside servers for them all
  (`MishkaAutomation.Hub.Catalog.for_each/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{AloneWhen, Caller, Catalog, Group, Numbers, Rules, Servers}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.Hub.Protocol.{AshAi, Full}
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubClient, HubOAuthClient, HubServer}
  alias MishkaAutomation.Resources.Preparations.{HubCallRows, HubClientRows}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{FormState, Helpers}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState

  require Ash.Query

  @outside_fields [
    :id,
    :site_id,
    :kind,
    :url,
    :name,
    :prefix,
    :group,
    :first_rule,
    :tools,
    :health,
    :down_since,
    :auth
  ]
  @door [
    :find_tools,
    :describe_tool,
    :call_tool,
    :decision_status,
    :decision_add_line,
    :decision_take_back,
    :lua_docs,
    :lua_eval
  ]

  # How a call ended, as the calls filter of a server's and a client's page splits them.
  @ends [:ok, :asked, :not_done]

  @typedoc "One tool group as the page draws it."
  @type group :: %{
          key: String.t(),
          label: String.t(),
          summary: String.t() | nil,
          path: String.t(),
          mode: :search | :full,
          open_to: :staff | :site_user,
          tools: non_neg_integer(),
          sources: [%{name: String.t(), tools: pos_integer()}],
          off?: boolean(),
          starts_keys?: boolean()
        }

  @typedoc "One server behind the hub: an installed application and its tools."
  @type server :: %{
          app: atom() | nil,
          key: String.t() | :other,
          name: String.t(),
          tools: non_neg_integer(),
          off: non_neg_integer(),
          off_tools: [%{name: String.t(), why: :off | :never | :nowhere}],
          person: non_neg_integer(),
          dropped: non_neg_integer(),
          reads: non_neg_integer(),
          elsewhere: [%{key: String.t(), label: String.t(), tools: pos_integer()}],
          health: :healthy | :some_off | :failing | :off,
          numbers: MishkaAutomation.Hub.Numbers.server_numbers() | nil
        }

  @doc """
  The facts of the page for `actor` on `site_id` (nil on All sites) at `origin`, the site's own
  address (`origin/1`, `"https://example.com"`): the catalogue's counts, groups, servers and Automation's
  tools, the site's numbers of the day, and the clients `actor` may see (`all`, and `connected`
  now).
  """
  @spec read(map(), String.t() | nil, String.t()) :: {:ok, map()} | {:error, term()}
  def read(actor, site_id, origin) do
    every = Catalog.tools()
    tools = Catalog.seen_by(every, actor)
    offered = Catalog.offered_on(tools, site_id)
    scope = Numbers.scope(actor, site_id)

    with {:ok, numbers} <- Numbers.of(scope),
         {:ok, by_server} <- Numbers.inside(scope, owners(every)),
         {:ok, clients} <- clients(actor, site_id),
         {:ok, {outside, servers}} <- outside_servers(actor, site_id) do
      outside_all = Enum.flat_map(servers, &Servers.hub_tools/1)
      outside_tools = Catalog.on_site(outside_all, site_id)
      counted = Catalog.count(offered ++ outside_tools)
      caller = page_caller(actor, site_id)
      listed = listed(Catalog.groups(), caller)

      {:ok,
       %{
         address: address(origin),
         tools: counted.tools,
         sources: counted.sources,
         server_rows:
           tools
           |> servers(site_id)
           |> Enum.map(&numbered(&1, Map.get(by_server, &1.key))),
         groups: groups(offered ++ outside_tools, listed, site_id),
         findable: listed |> Map.get("all", []) |> Enum.count(&(&1.risk == :read)),
         agent:
           Agent.of(site_id, Enum.filter(tools, &Catalog.app_on?(&1.app, site_id)) ++ outside_all),
         numbers: numbers,
         connected: clients.connected,
         clients: clients,
         outside: outside,
         per_person: Enum.count(servers, &Servers.per_person?(&1.auth)),
         unreachable: unreachable(servers),
         site_id: site_id
       }}
    end
  end

  # The outside servers that do not answer, for the banner: who, since when, how many tools are
  # off the hub with it and how many workflow steps call them (one read of each down server's
  # site's workflows, only when one is down: one site's on a site, each such site's on All sites).
  defp unreachable(servers) do
    down = Enum.filter(servers, &(&1.health == :unreachable))

    waiting =
      down
      |> Enum.group_by(& &1.site_id, & &1.prefix)
      |> Enum.flat_map(fn {site, prefixes} -> steps_on(site, prefixes) end)
      |> Map.new()

    for server <- down do
      %{
        id: server.id,
        name: server.name,
        since: server.down_since,
        tools: length(server.tools || []),
        waiting: Map.get(waiting, {server.site_id, server.prefix})
      }
    end
  end

  defp steps_on(site_id, prefixes) do
    case Numbers.server_steps(site_id, prefixes) do
      {:ok, waiting} -> Enum.map(waiting, fn {prefix, steps} -> {{site_id, prefix}, steps} end)
      {:error, _error} -> []
    end
  end

  @doc """
  How many tools `client` sees now: those its next call through the door would be handed
  (`MishkaAutomation.Hub.Auth.caller_of/2`, then `MishkaAutomation.Hub.Catalog.for/2`), its
  person's permissions, its group, its read only switch and the site's choices and rules
  included; nil when it cannot connect (revoked, ended, its MCP off or gone, its person gone or
  no longer allowed). The reads of the door's sign-in (its person, a made MCP's row, its maker
  when another person made it) and one of the site's outside servers.
  """
  @spec tools_seen(HubClient.t()) :: non_neg_integer() | nil
  def tools_seen(%HubClient{} = client), do: tools_held(client).sees

  @doc """
  The tools of `tools_seen/1` as One client's page counts them: how many it `sees`, how many of
  those ask a person first (`asks`), and whether none of them changes anything (`reads?`). Of the
  list its agent gets, counted as `tools/list` answers it
  (`MishkaAutomation.Hub.Protocol.Full.as_listed/3`): how many it leaves out (`unlisted`: a name no
  client takes, `MishkaAutomation.Hub.Protocol.Full.listable/1`), and how many it holds (`listed`),
  the hub's `own` among them; 0 and nil for a client that searches, and nil for a machine's agents,
  each with the list of its one task. `maker_lost?` says that a client which cannot connect
  stopped because of its maker (`MishkaAutomation.Hub.Auth.maker_lost?/1`). Its cost is
  `tools_seen/1`'s, and those two reads again for a client that cannot connect.
  """
  @spec tools_held(HubClient.t()) :: %{
          sees: non_neg_integer() | nil,
          asks: non_neg_integer(),
          reads?: boolean(),
          unlisted: non_neg_integer(),
          listed: non_neg_integer() | nil,
          own: non_neg_integer(),
          maker_lost?: boolean()
        }
  def tools_held(%HubClient{group: key} = client) do
    case MishkaAutomation.Hub.Auth.caller_of(client) do
      {:ok, caller} ->
        tools = Catalog.for(caller, key)
        outside = Enum.filter(tools, & &1.server_id)
        verdicts = Catalog.verdicts(caller, key, Enum.map(tools, & &1.name), outside)

        caller
        |> listed(client, tools)
        |> Map.merge(%{
          sees: length(tools),
          asks: Enum.count(verdicts, &match?({_name, {:ok, _tool, %{cap: :ask}}}, &1)),
          reads?: Enum.all?(tools, &(&1.risk == :read)),
          maker_lost?: false
        })

      {:error, _cannot} ->
        %{
          sees: nil,
          asks: 0,
          reads?: client.read_only,
          unlisted: 0,
          listed: nil,
          own: 0,
          maker_lost?: MishkaAutomation.Hub.Auth.maker_lost?(client)
        }
    end
  end

  # The caller's group is the one the door lists by: the client's own way to send tools is in it.
  defp listed(%{tool_group: group, site_id: site_id} = caller, client, tools) do
    case Full.as_listed(group, tools, site_id) do
      %Group{mode: :full} ->
        sent = length(Full.listable(tools))
        own = length(AshAi.own_tools(caller))
        whole = if client.kind != :runner, do: sent + own
        %{unlisted: length(tools) - sent, listed: whole, own: own}

      _searched ->
        %{unlisted: 0, listed: nil, own: 0}
    end
  end

  @doc """
  The tools `client` called today, by name, as the hub has them now: one the site
  turned off since is still listed, one no longer installed is not, nor are the hub's own
  (`find_tools` and the rest of `door/0`). Two queries: the names called and the site's outside
  servers.
  """
  @spec tools_called(HubClient.t()) :: {:ok, [MishkaAutomation.Hub.Tool.t()]} | {:error, term()}
  def tools_called(%HubClient{id: id, site_id: site_id}) do
    with {:ok, [_one | _more] = names} <- Numbers.tools_today(site_id, id) do
      called = MapSet.new(names)

      tools =
        site_id
        |> Catalog.site_known()
        |> Enum.filter(&MapSet.member?(called, &1.name))
        |> Enum.sort_by(& &1.name)

      {:ok, tools}
    end
  end

  @doc """
  The newest `limit` calls of `client`, newest first, as `actor` may read them on its site: what
  One client's Recent calls list and its live status read. One query.
  """
  @spec recent_calls(HubClient.t(), map(), pos_integer()) ::
          {:ok, [MishkaAutomation.HubCall.t()]} | {:error, term()}
  def recent_calls(%HubClient{id: id, site_id: site_id}, actor, limit \\ 10) do
    MishkaAutomation.HubCall
    |> Ash.Query.filter(client_id == ^id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(limit)
    |> Ash.Query.select([:client_id, :tool, :outcome, :reason, :answer, :args, :inserted_at])
    |> Ash.read(actor: actor, tenant: site_id)
  end

  @typedoc "Which calls a page keeps to, as its table's fixed filters name them."
  @type kept_calls :: %{
          optional(:client) => String.t(),
          optional(:tool) => String.t(),
          optional(:tools) => [String.t()],
          optional(:of_site) => String.t()
        }

  @doc """
  How many calls of the log `actor` may read on `site_id` (every site's for a master on All sites)
  are kept by `kept`, the fixed filters of the table beside them: `all`, and by how they ended
  `ok`, `asked` and `not_done` (refused or failed). One aggregate through the table's own read, so
  each count matches its list.
  """
  @spec call_counts(map(), String.t() | nil, kept_calls()) ::
          {:ok, %{String.t() => non_neg_integer()}} | {:error, term()}
  def call_counts(actor, site_id, kept) do
    action = (is_nil(site_id) && :master_hub_log) || :hub_log
    args = %{client_id: kept[:client], tool: kept[:tool]}
    by_end = &HubCallRows.ended(Ash.Query.new(MishkaAutomation.HubCall), &1)

    MishkaAutomation.HubCall
    |> Ash.Query.for_read(action, args, actor: actor, tenant: site_id)
    |> Ash.Query.unset([:sort, :load])
    |> then(&if(kept[:tools], do: HubCallRows.on_tools(&1, kept.tools), else: &1))
    |> then(&if(kept[:of_site], do: HubCallRows.of_site(&1, kept.of_site), else: &1))
    |> Ash.aggregate(
      [{:all, :count} | for(word <- @ends, do: {word, :count, query: by_end.(to_string(word))})],
      actor: actor,
      tenant: site_id
    )
    |> case do
      {:ok, counts} ->
        {:ok, Map.new([:all | @ends], &{Atom.to_string(&1), counts[&1] || 0})}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  How many clients `actor` may see on `site_id` (every site's for a master on All sites): `all`,
  those `connected` now, the access `keys` and the `agents` signed in through OAuth. One
  aggregate through the Clients table's own read, so each matches its list.
  """
  @spec clients(map(), String.t() | nil) ::
          {:ok,
           %{
             all: non_neg_integer(),
             connected: non_neg_integer(),
             keys: non_neg_integer(),
             agents: non_neg_integer()
           }}
          | {:error, term()}
  def clients(actor, site_id) do
    action = (is_nil(site_id) && :master_hub_list) || :hub_list

    HubClient
    |> Ash.Query.for_read(action, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.unset([:sort, :load])
    |> Ash.aggregate(
      [
        {:all, :count},
        {:connected, :count,
         query: HubClientRows.in_state(Ash.Query.new(HubClient), "connected")},
        {:keys, :count, query: HubClientRows.of_kind(Ash.Query.new(HubClient), "key")},
        {:agents, :count, query: HubClientRows.of_kind(Ash.Query.new(HubClient), "agent")}
      ],
      actor: actor,
      tenant: site_id
    )
    |> case do
      {:ok, counts} -> {:ok, Map.new(counts, fn {name, count} -> {name, count || 0} end)}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  What the hub page's drawers of the ways in besides a key read when one opens, on `site_id`:
  `registration` (whether agents may register themselves, `MishkaAutomation.Hub.Settings`),
  `registered` (how many agents registered there, `MishkaAutomation.HubOAuthClient`), and the
  outside servers `actor` may see, each with whether each person signs in there (`per_person`),
  how many people did (`signed_in`) and how long an answer may be before it is shortened
  (`shorten_after`), at most `:most` of them (20), `more?` when others follow; `per_person: true` keeps
  those where each person signs in. Two queries.

  On All sites (nil) the servers are every site's, each with its site's name (`site`), by site and name;
  what each site lets agents do is its own, so `registration` and `registered` are nil there. One query.
  """
  @spec ways_in(map(), String.t() | nil, most: pos_integer(), per_person: boolean()) ::
          {:ok, map()} | {:error, term()}
  def ways_in(actor, site_id, opts \\ [])

  def ways_in(actor, nil, opts) do
    servers =
      HubServer
      |> Ash.Query.for_read(:master_hub_list, %{}, actor: actor)
      |> Ash.Query.unset([:load, :sort])
      |> Ash.Query.load(site: [:name])
      |> Ash.Query.sort([{"site.name", :asc}, {:name, :asc}, {:id, :asc}])

    with {:ok, found} <- ways_servers(servers, opts),
         do: {:ok, Map.merge(found, %{registration: nil, registered: nil})}
  end

  def ways_in(actor, site_id, opts) do
    servers =
      HubServer
      |> Ash.Query.for_read(:hub_list, %{}, actor: actor, tenant: site_id)
      |> Ash.Query.unset([:load, :sort])
      |> Ash.Query.sort(name: :asc, id: :asc)

    with {:ok, registered} <- Ash.count(HubOAuthClient, tenant: site_id, authorize?: false),
         {:ok, found} <- ways_servers(servers, opts) do
      registration? = HubSettings.registration?(site_id)
      {:ok, Map.merge(found, %{registration: registration?, registered: registered})}
    end
  end

  defp ways_servers(query, opts) do
    with {:ok, %{results: servers, more?: more?}} <-
           query
           |> signed_in_at(opts[:per_person] == true)
           |> Ash.Query.select([:id, :name, :auth, :shorten_after, :site_id])
           |> Ash.Query.aggregate(:signed_in, :count, :sign_ins,
             authorize?: false,
             multitenancy: :bypass
           )
           |> Ash.read(page: [limit: Keyword.get(opts, :most, 20), offset: 0]) do
      {:ok, %{servers: Enum.map(servers, &ways_server/1), more?: more?}}
    end
  end

  defp signed_in_at(query, false), do: query

  defp signed_in_at(query, true) do
    keys = for %{key: key} <- Servers.auths(), Servers.per_person?(key), do: key
    Ash.Query.filter(query, auth in ^keys)
  end

  defp ways_server(server) do
    %{
      id: server.id,
      name: server.name,
      site: Helpers.site_name(server),
      per_person: Servers.per_person?(server.auth),
      signed_in: server.aggregates[:signed_in] || 0,
      shorten_after: server.shorten_after
    }
  end

  @doc """
  How many outside servers (`MishkaAutomation.HubServer`, #183) `actor` may see on `site_id`
  (every site's for a master on All sites), through the Outside table's own read, so it matches
  its list. Someone who may not see the servers counts none. On one site it is one read of the
  servers, whose tools the page counts with the CMS's own (`MishkaAutomation.Hub.Catalog.count/1`,
  as the Library does); on All sites one count, since the Library counts no outside tools there.
  """
  @spec outside(map(), String.t() | nil) :: {:ok, non_neg_integer()}
  def outside(actor, site_id) do
    with {:ok, {count, _servers}} <- outside_servers(actor, site_id), do: {:ok, count}
  end

  defp outside_servers(actor, nil) do
    case HubServer
         |> Ash.Query.for_read(:master_hub_list, %{}, actor: actor)
         |> Ash.count() do
      {:ok, count} -> {:ok, {count, []}}
      {:error, _forbidden} -> {:ok, {0, []}}
    end
  end

  defp outside_servers(actor, site_id) do
    case HubServer
         |> Ash.Query.for_read(:hub_list, %{}, actor: actor, tenant: site_id)
         |> Ash.Query.unset([:load])
         |> Ash.Query.select(@outside_fields)
         |> Ash.read() do
      {:ok, servers} -> {:ok, {length(servers), servers}}
      {:error, _forbidden} -> {:ok, {0, []}}
    end
  end

  @doc """
  Where agents reach the hub of `site_id`: the site's own address, its host as
  `MishkaCmsCore.Helpers.site_url/2` writes it (the endpoint's scheme and port, so a local
  `site-a.localhost` reads `http://site-a.localhost:4030`), since the door finds the site by the
  request's host and each site has its own address. On All sites (nil) the master site's, which a
  page marks "Master site"; `""` while the site is not known. From the sites in
  memory (`MishkaCmsCore.Runtime.States.SiteState`), no query.
  """
  @spec origin(String.t() | nil) :: String.t()
  def origin(site_id) when is_binary(site_id), do: site_id |> SiteState.get() |> origin_of()
  def origin(nil), do: origin_of(SiteState.get_by_master())

  defp origin_of({:ok, %{host: host}}) when is_binary(host) and host != "",
    do: MishkaCmsCore.Helpers.site_url(host, "/")

  defp origin_of(_unknown), do: ""

  @doc "The address of the group `path` at `origin`; `all`, the group that holds every tool, unless given."
  @spec address(String.t(), String.t()) :: String.t()
  def address(origin, path \\ "all"), do: String.trim_trailing(origin, "/") <> "/mcp/" <> path

  @doc """
  Every tool group with its tools and how they are sent (see the moduledoc). Its `tools` and
  `sources` count the tools of `tools` it holds (`Catalog.held/2`): the tools the site offers, as
  the MCP's own page counts them (`MishkaAutomation.Hub.Page.McpPage`). Its `mode` is of what a
  person would be handed, `listed` by group key (`Catalog.for_each/2`), the held tools for a
  group `listed` does not name. `off?` says whether `site_id` (nil: All sites' own value) turned
  it off (`MishkaAutomation.Hub.Settings.group_off?/2`, ADR 0028): it is still listed, so it can be
  turned on again. `starts_keys?` says it is the group `site_id`'s new keys start on
  (`MishkaAutomation.Hub.Settings.key_defaults/1`), which cannot be turned off.
  """
  @spec groups(
          [MishkaAutomation.Hub.Tool.t()],
          %{String.t() => [MishkaAutomation.Hub.Tool.t()]},
          String.t() | nil
        ) :: [group()]
  def groups(tools \\ Catalog.tools(), listed \\ %{}, site_id \\ nil) do
    key_group = HubSettings.key_defaults(site_id).group

    for %Group{} = group <- Catalog.groups() do
      held = Catalog.held(tools, group)
      mode = Full.as_listed(group, Map.get(listed, group.key, held), site_id).mode

      %{
        key: group.key,
        label: words(group.label),
        summary: group.summary && words(group.summary),
        path: Group.address(group),
        mode: mode,
        open_to: group.open_to,
        tools: length(held),
        sources: sources(held),
        off?: HubSettings.group_off?(group.key, site_id),
        starts_keys?: group.key == key_group
      }
    end
  end

  # The servers a group's tools come from, the most tools first: its drawer's "Servers in it".
  defp sources(tools) do
    tools
    |> Enum.frequencies_by(&(&1.source || gettext("Other")))
    |> Enum.map(fn {name, count} -> %{name: name, tools: count} end)
    |> Enum.sort_by(&{-&1.tools, &1.name})
  end

  @doc """
  The names of the fixed tools of the door (`MishkaAutomation.HubDoor`) that a client of a
  searched group gets instead of the whole list.
  """
  @spec door() :: [String.t()]
  def door, do: Enum.map(@door, &Atom.to_string/1)

  @doc """
  The groups of the hub that hold the tool `name`, each `%{key, label, path, open_to, mode}`, in the
  catalogue's order: `[]` when no installed extension declares it. `mode` is how the group is
  really handed on `site_id` (`MishkaAutomation.Hub.Protocol.Full.as_listed/3` over the tools the
  site offers that it holds; on All sites those some active site offers): a group listed in full whose list
  is over the budget says `:search`, as an agent gets it. No query.
  """
  @spec groups_of(String.t(), String.t() | nil) :: [map()]
  def groups_of(name, site_id \\ nil) when is_binary(name) do
    tools = Catalog.tools()

    case Enum.find(tools, &(&1.name == name)) do
      nil ->
        []

      tool ->
        offered = Catalog.offered_on(tools, site_id)

        for %Group{} = group <- Catalog.groups(), Group.holds?(group, tool) do
          %{
            key: group.key,
            label: words(group.label),
            path: Group.address(group),
            open_to: group.open_to,
            mode: Full.as_listed(group, Catalog.held(offered, group), site_id).mode
          }
        end
    end
  end

  @doc """
  What the tool group `key` reads as where a person sees it: its catalogue label, translated now
  (`"dev"` reads "Automation"), or the key itself when no installed extension declares that group
  any more. No query.
  """
  @spec group_label(String.t() | nil) :: String.t()
  def group_label(key) do
    case Catalog.group(key) do
      %Group{label: label} -> words(label)
      nil -> to_string(key)
    end
  end

  @doc """
  The last part of the address of the tool group `key` (`/mcp/<path>`), as its card shows it: its
  `path` (`file_seller` is at `file-seller`), else the key, also for a group no installed
  extension declares any more. No query.
  """
  @spec group_path(String.t()) :: String.t()
  def group_path(key) do
    case Catalog.group(key) do
      %Group{} = group -> Group.address(group)
      nil -> key
    end
  end

  defp words(text), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", text)

  # The tools each group hands `caller`, with one read of the outside servers for them all.
  defp listed(_groups, nil), do: %{}
  defp listed(groups, caller), do: Catalog.for_each(caller, Enum.map(groups, & &1.key))

  defp page_caller(_actor, nil), do: nil

  defp page_caller(actor, site_id) do
    case Caller.builder(%{
           user: AccessPermissions.with_permissions(actor),
           site_id: site_id,
           group: "all",
           read_only: false
         }) do
      {:ok, caller} -> caller
      {:error, _not_a_person} -> nil
    end
  end

  @doc """
  The servers behind the hub: each source of tools (`MishkaAutomation.Hub.Catalog.count/1`), the
  most tools first. The CMS's own tools are one, whether their resource names an application or
  not, as in the Library. On `site_id`, `tools` counts the ones the site offers, `off` the ones it
  turned off or set to Never, `person` the ones a rule keeps for a person to run in the admin (a
  permanent removal, a payment, #201), `off_tools` names each of the `off` ones with why
  (`:off`, turned off for the site; `:never`, Never there; `:nowhere` on All sites, no active
  site offers it), and `health` says how the server stands there (see the
  moduledoc; `numbered/2` adds the calls). On All sites (nil) `tools` counts the ones some active
  site offers and `off` the rest, as the card and a built-in MCP's page count them
  (`MishkaAutomation.Hub.Catalog.offered_on/2`), but for those some active site's rules keep for a
  person, which count in `person` there too: a tool no agent may run is not called turned off.
  `dropped` counts its declared tools the hub left out, whose input schema did not build or whose
  declaration is not valid (`MishkaAutomation.Hub.Catalog.dropped/0`); a source all of whose
  tools were left out is a row of no tools, so its reason still shows.

  A server's tools may sit in more than one built-in MCP: its own, the one holding the most of
  them, and others, such as an extension's tools of a person's own account in "My account".
  `elsewhere` lists those others with how many of its counted tools each holds that its own does
  not, so the row says "95 tools · 6 in My account" where its MCP's card counts 89. No query.
  """
  @spec servers([MishkaAutomation.Hub.Tool.t()], String.t() | nil) :: [server()]
  def servers(tools \\ Catalog.tools(), site_id \\ nil) do
    offered = tools |> Catalog.offered_on(site_id) |> MapSet.new(& &1.name)
    person? = person_kept(site_id)
    why = off_why(site_id)
    built_in = Enum.filter(Catalog.groups(), &(&1.holds == :listed and not Group.made?(&1)))
    lost = Enum.frequencies_by(Catalog.dropped(), & &1.source)

    lost
    |> Map.new(fn {source, _count} -> {source, []} end)
    |> Map.merge(Enum.group_by(tools, & &1.source))
    |> Enum.map(fn {source, held} ->
      app = Enum.find_value(held, & &1.app)
      {kept, held_back} = Enum.split_with(held, &MapSet.member?(offered, &1.name))

      %{
        app: app,
        key: source || :other,
        name: source || gettext("Other"),
        tools: length(kept),
        reads: Enum.count(kept, &(&1.risk == :read)),
        elsewhere: elsewhere(kept, built_in),
        dropped: Map.get(lost, source, 0),
        numbers: nil
      }
      |> Map.merge(standing(Catalog.app_on?(app, site_id), held_back, person?, why))
    end)
    |> Enum.sort_by(&{-&1.tools, &1.name})
  end

  @doc """
  The inside server `key` names (`server/0`'s `key`, "other" for the tools of no named source) as
  `actor` sees it on `site_id` (nil: All sites), with `listed`, its tools that `actor` may see, and
  `names`, the name of every tool of it, whose calls its row on the hub counts. No query.
  """
  @spec site_server(map(), String.t() | nil, String.t()) :: {:ok, map()} | {:error, :not_found}
  def site_server(actor, site_id, key) do
    every = Catalog.tools()
    tools = Catalog.seen_by(every, actor)

    case Enum.find(servers(tools, site_id), &(to_string(&1.key) == key)) do
      nil ->
        {:error, :not_found}

      server ->
        of_it? = &((&1.source || :other) == server.key)
        listed = tools |> Enum.filter(of_it?) |> Enum.sort_by(& &1.name)
        names = for tool <- every, of_it?.(tool), do: tool.name
        {:ok, Map.merge(server, %{listed: listed, names: names})}
    end
  end

  # How a server stands where its application is on or off: the tools it holds back turned off
  # (each named, with why) or kept for a person, and its health.
  defp standing(false, _held_back, _person?, _why),
    do: %{off: 0, off_tools: [], person: 0, health: :off}

  defp standing(true, held_back, person?, why) do
    {person, off} = Enum.split_with(held_back, person?)
    off_tools = Enum.map(off, &%{name: &1.name, why: why.(&1)})

    %{
      off: length(off),
      off_tools: off_tools,
      person: length(person),
      health: (off == [] && :healthy) || :some_off
    }
  end

  # Why a tool the site does not offer is held back, from the settings in memory: turned off
  # there, or Never there; on All sites, no active site offers it.
  defp off_why(nil), do: fn _tool -> :nowhere end

  defp off_why(site_id) do
    off = StandIns.tools_off(site_id)
    &((MapSet.member?(off, &1.name) && :off) || :never)
  end

  # The built-in MCPs other than a server's own that hold some of its `kept` tools, each with how
  # many its own does not hold. Its own is the one holding the most of them.
  defp elsewhere(kept, groups) do
    holding =
      groups
      |> Enum.map(fn group -> {group, Enum.filter(kept, &Group.holds?(group, &1))} end)
      |> Enum.reject(fn {_group, held} -> held == [] end)
      |> Enum.sort_by(fn {group, held} -> {-length(held), group.key} end)

    case holding do
      [{own, _held} | others] ->
        for {group, held} <- others,
            count = Enum.count(held, &(not Group.holds?(own, &1))),
            count > 0,
            do: %{key: group.key, label: words(group.label), tools: count}

      [] ->
        []
    end
  end

  # Whether a tool the site does not offer is a person's there (`Catalog.person?/2`), from the
  # rules in memory; on All sites, a person's on some active site.
  defp person_kept(nil) do
    sets =
      SiteState.get_active_sites() |> Enum.map(&Rules.of(&1.id)) |> Enum.uniq_by(&Rules.alike/1)

    fn tool -> tool.risk == :person or Enum.any?(sets, &Catalog.person?(&1, tool)) end
  end

  defp person_kept(site_id) do
    set = Rules.of(site_id)
    &Catalog.person?(set, &1)
  end

  @doc """
  `server` with its last 24 hours' `numbers` (`MishkaAutomation.Hub.Numbers.inside/3`, nil with
  no call): a server on the site whose calls failed reads `:failing`.
  """
  @spec numbered(server(), Numbers.server_numbers() | nil) :: server()
  def numbered(%{health: health} = server, %{failed: failed} = numbers)
      when failed > 0 and health != :off,
      do: %{server | numbers: numbers, health: :failing}

  def numbered(server, numbers), do: %{server | numbers: numbers}

  @typedoc "What a site chose for its tools, read once for a list of them (`tool_choices/1`)."
  @type tool_choices :: {%{String.t() => atom()}, MapSet.t(), Rules.t() | nil}

  @doc "What `site_id` (nil: All sites) chose for its tools, for `tool_standing/3`. No query."
  @spec tool_choices(String.t() | nil) :: tool_choices()
  def tool_choices(site_id) do
    {StandIns.tool_policies(site_id), StandIns.tools_off(site_id), site_id && Rules.of(site_id)}
  end

  @doc """
  What an agent may do with `tool` under `choices`: `:off` when it is turned off, else the hub's
  verdict (`:alone`, `:ask`, `:person` or `:never`, `MishkaAutomation.Hub.Rules.verdict/4`, with
  the rules of `group` when one is given), the same answer the door gives. On All sites, where no
  site's rules hold, what All sites chose for it, or its default. No query.
  """
  @spec tool_standing(map(), tool_choices(), Group.t() | nil) ::
          :off | :alone | :ask | :person | :never
  def tool_standing(tool, {_policies, off, _rules} = choices, group \\ nil) do
    case MapSet.member?(off, tool.name) do
      true -> :off
      false -> tool_verdict(tool, choices, group).cap
    end
  end

  @doc """
  What stands beside `tool_standing/3`'s answer: when a tool that runs alone asks, or what one that
  asks by its own default does alone (`MishkaAutomation.Hub.AloneWhen.beside/2`), nil when nothing
  does or the tool is off. No query.
  """
  @spec tool_beside(map(), tool_choices(), Group.t() | nil) :: String.t() | nil
  def tool_beside(tool, {_policies, off, _rules} = choices, group \\ nil) do
    if not MapSet.member?(off, tool.name),
      do: AloneWhen.beside(tool, tool_verdict(tool, choices, group))
  end

  defp tool_verdict(tool, {policies, _off, nil}, _group) do
    %{
      cap: StandIns.policy_of(tool, policies),
      source: if(is_map_key(policies, tool.name), do: :policy, else: :default)
    }
  end

  defp tool_verdict(tool, {_policies, _off, rules}, group),
    do: Rules.verdict(rules, tool, nil, group)

  # The server each tool belongs to, as `servers/1` keys them.
  defp owners(tools), do: Map.new(tools, &{&1.name, &1.source || :other})

  @doc """
  The tool groups of `site_id` as a key form's choices: the groups in code, then the MCPs the site
  made (#188), each with its count of tools. A group in code counts the tools the site offers that
  it holds (`MishkaAutomation.Hub.Catalog.site_tools/1`), as the hub page's card and its own page
  count them for `viewer` (`MishkaAutomation.Hub.Catalog.site_tools/2`: a site user never counts a
  master's tool); a made MCP the tools it holds, its picks and its whole sections
  (`MishkaAutomation.Hub.Catalog.made_names/2`), as its row does. Two reads, the site's MCPs and its
  outside servers, and the site's tool settings; none with no site.
  """
  @spec group_options(String.t() | nil, map() | nil) :: [keyword()]
  def group_options(site_id, viewer) do
    tools = Catalog.site_tools(site_id, viewer)

    for group <- Catalog.groups(site_id), do: group_option(group, tools)
  end

  @doc """
  The tool groups of `site_id` as one client's page lists them (#67), in the hub's order: each
  `%{key, label, summary, path, tools}`, counted as `group_options/2` counts them. Its two reads.
  """
  @spec group_rows(String.t(), map() | nil) :: [
          %{
            key: String.t(),
            label: String.t(),
            summary: String.t() | nil,
            path: String.t(),
            tools: non_neg_integer()
          }
        ]
  def group_rows(site_id, viewer) do
    tools = Catalog.site_tools(site_id, viewer)

    for group <- Catalog.groups(site_id) do
      {label, summary, count} = group_told(group, tools)

      %{
        key: group.key,
        label: label,
        summary: summary,
        path: Group.address(group),
        tools: count
      }
    end
  end

  # A group's name and what it is for, in the reader's language when it is one in code, and how
  # many of `tools` it holds.
  defp group_told(group, tools) do
    case Group.made?(group) do
      true ->
        {group.label, group.summary, length(Catalog.made_names(group, tools))}

      false ->
        {words(group.label), group.summary && words(group.summary),
         Enum.count(tools, &Group.holds?(group, &1))}
    end
  end

  defp group_option(group, tools) do
    {label, summary, count} = group_told(group, tools)

    [
      label:
        gettext(
          ".input {$count :number}\n.match $count\none {{{$group} · 1 tool}}\n* {{{$group} · {$count} tools}}",
          group: label,
          count: count
        ),
      value: group.key,
      description: summary
    ]
  end

  @doc "The tool groups as the server form's choices."
  @spec server_group_options() :: [{String.t(), String.t()}]
  def server_group_options,
    do:
      for(
        group <- Catalog.groups(),
        do: {Gettext.dgettext(MishkaCmsCore.Gettext, "default", group.label), group.key}
      )

  @doc "The kinds of outside server as the server form's choice cards."
  @spec kind_options() :: [keyword()]
  def kind_options do
    for kind <- Servers.kinds(),
        do: [
          label: translated(kind.label),
          value: kind.key,
          description: translated(kind.summary)
        ]
  end

  @doc """
  The ways to sign in at an outside server as the server form's choice cards. For an API
  (`api_kind?/1`) the sign-in of each person is drawn pale, with why.
  """
  @spec auth_options(map()) :: [keyword()]
  def auth_options(state) do
    api? = api_kind?(state)

    for auth <- Servers.auths() do
      not_yet? = api? and Servers.per_person?(auth.key)

      [
        label: translated(auth.label),
        value: auth.key,
        description:
          if(not_yet?, do: gettext("Not yet for an API."), else: translated(auth.summary)),
        disabled: not_yet?
      ]
    end
  end

  @doc """
  The server form's `on_validate` hook: while the kind picked is an API, a sign-in of each person, which
  an API does not have yet, gives way to one shared key.
  """
  @spec fitting_auth(map(), map()) :: map()
  def fitting_auth(%{"form" => %{"kind" => "openapi"} = form} = params, _state) do
    case Servers.per_person?(form["auth"] || "oauth") do
      true -> put_in(params["form"]["auth"], "key")
      false -> params
    end
  end

  def fitting_auth(params, _state), do: params

  @doc "What a server's tools may do at first, as the server form's choice cards."
  @spec first_rule_options() :: [keyword()]
  def first_rule_options do
    [
      [
        label: gettext("Ask first, except reading"),
        value: "by_risk",
        description:
          gettext(
            "A tool you confirmed as only reading runs alone; every other asks a person first."
          )
      ],
      [
        label: gettext("Always ask first"),
        value: "ask",
        description: gettext("Every tool asks a person first.")
      ],
      [
        label: gettext("Off until I choose"),
        value: "off",
        description: gettext("No tool runs until you set it in the Library.")
      ]
    ]
  end

  @doc """
  Which addresses a server may have, as the server form says it: the hosts of
  `MishkaAutomation.Hub.Servers.private_hosts/0`, which the app's config lets the hub call, are named.
  """
  @spec address_text() :: String.t()
  def address_text do
    case Servers.private_hosts() do
      [] ->
        gettext("Only https. The hub never calls an address inside your own network.")

      hosts ->
        gettext(
          "Only https, and http too for {$hosts}, which the setup of this app allows. The hub calls no other address inside your own network.",
          hosts: Localized.list(hosts)
        )
    end
  end

  @doc "What the sign-in picked in the server form means for the people who use its tools."
  @spec sign_in_text(map()) :: String.t()
  def sign_in_text(state) do
    case state |> FormState.value(:auth, "oauth") |> Servers.per_person?() do
      true ->
        gettext(
          "A person signs in the first time they use a tool of this server. Until then they do not see its tools."
        )

      false ->
        gettext(
          "Nobody signs in: whoever may use this server sees its tools at once, as the rules of this site let them."
        )
    end
  end

  @doc "Whether the server form's sign-in is a shared key."
  @spec key_sign_in?(map()) :: boolean()
  def key_sign_in?(state), do: FormState.value(state, :auth, "oauth") == "key"

  @doc "Whether the server form's kind is an API, which has the address of its description too."
  @spec api_kind?(map()) :: boolean()
  def api_kind?(state), do: FormState.value(state, :kind, "mcp") == "openapi"

  defp translated(nil), do: nil
  defp translated(text), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", text)

  @doc """
  How long a key lasts, as a key form's choices: 30 days, 90 days and 6 months, with the site's
  own days for a new key among them, in order, when it is none of those.
  """
  @spec end_options(pos_integer()) :: [{String.t(), String.t()}]
  def end_options(days \\ 90) do
    [{gettext("6 months, the longest"), "180"} | Enum.map([30, 90, days], &days_option/1)]
    |> Enum.uniq_by(&elem(&1, 1))
    |> Enum.sort_by(&String.to_integer(elem(&1, 1)))
  end

  defp days_option(days),
    do:
      {gettext(".input {$count :number}\n.match $count\none {{1 day}}\n* {{{$count} days}}",
         count: days
       ), Integer.to_string(days)}
end
