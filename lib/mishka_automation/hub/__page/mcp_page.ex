# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.McpPage do
  @moduledoc """
  What One MCP (`MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Mcp`, #188, design board MCP)
  shows of one MCP, built in or made on a site, as one map (`t:t/0`), so its tabs draw the two
  kinds the same way.

  `read/3` finds the MCP of a key for a reader: a group in code by its key or its address
  (`file_seller` or `file-seller`, no query), else the MCP the reader's site made (one read, by
  its unique key), or for a master on All sites the MCP of that key on the site `site` names (any
  site's when none is named), then its count of listed people in that site's tenant (a second
  read; an aggregate over a bypassed read has no tenant to count in). Another site's MCP, or a key
  nobody declared, is `{:error, :not_found}`. A made MCP's `group` is built from that row
  (`MishkaAutomation.Hub.Catalog.made_group/1`, no read), paused or not, so a paused MCP keeps its
  own rules and verdicts; nobody gets its tools while it is paused (`what_gets/2`).

  `closed?` is true for an MCP open to anyone on a site a master closed to MCPs without sign-in
  (`closed?/1`, from memory): nothing on its page can turn it on until a master opens the site.

  Its `tools` are the MCP's own: a made MCP's picks by name, each resolved against what the site
  offers now (`MishkaAutomation.Hub.Catalog.library/1`, one read of the outside servers); a pick
  no extension or server offers any more, or a master's tool read by a site user
  (`MishkaAutomation.Hub.Catalog.seen_by/2`), is kept with `here?: false`. An open MCP's pick a
  stranger may no longer call (its declaration or a rule changed, `MishkaAutomation.Hub.Open.offer/1`)
  is kept with `open?: false`, and its Tools tab says "No longer open to anyone". A built-in MCP holds the
  tools the site offers that its group holds and the reader may read of
  (`MishkaAutomation.Hub.Catalog.site_tools/2` and `held/2`, one read of the outside servers), as
  the hub page's card counts them. `numbers` are `MishkaAutomation.Hub.Numbers.by_group/3`'s for its key (two reads;
  on All sites every site's together).

  `off?` is true for a built-in MCP the site turned off (`MishkaAutomation.Hub.Settings.group_off?/2`,
  ADR 0028; nil site: All sites' own value): its page still opens, so it can be turned on again.
  """

  require Ash.Query

  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group, Numbers, Open}
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Accounts.User

  @typedoc "One tool of the MCP, as its Tools tab draws it."
  @type tool :: %{
          name: String.t(),
          summary: String.t() | nil,
          source: String.t() | nil,
          risk: atom() | nil,
          needs: [String.t()],
          default: atom(),
          here?: boolean(),
          open?: boolean()
        }

  @typedoc "One MCP as its page draws it."
  @type t :: %{
          key: String.t(),
          path: String.t(),
          name: String.t(),
          summary: String.t() | nil,
          built_in?: boolean(),
          group: Group.t(),
          record: HubMcp.t() | nil,
          site_id: String.t() | nil,
          access: atom(),
          reads_only: boolean(),
          paused?: boolean(),
          closed?: boolean(),
          off?: boolean(),
          starts_keys?: boolean(),
          tools: [tool()],
          listed: non_neg_integer() | nil,
          numbers: Numbers.group_numbers() | %{keys: nil, people: nil, calls: nil}
        }

  @doc """
  The MCP of `key` for `user` (see the moduledoc); `site` is the site a master on All sites asked
  for (`?site=`), ignored for anyone else.
  """
  @spec read(map(), String.t(), String.t() | nil) :: {:ok, t()} | {:error, :not_found}
  def read(user, key, site \\ nil) when is_binary(key) do
    case Catalog.group(key) || Catalog.at(nil, key) do
      %Group{mcp_id: nil} = group -> {:ok, built_in(group, user)}
      _made_or_none -> made(user, key, site)
    end
  end

  defp built_in(group, %{site_id: site_id} = user) do
    held = site_id |> Catalog.site_tools(user) |> Catalog.held(group)
    group = Full.as_listed(group, held, site_id)

    view(
      %{
        key: group.key,
        path: Group.address(group),
        name: words(group.label),
        summary: group.summary && words(group.summary),
        built_in?: true,
        group: group,
        record: nil,
        site_id: site_id,
        access: (group.open_to == :site_user && :everyone) || :staff,
        reads_only: group.reads_only,
        paused?: false,
        closed?: false,
        off?: MishkaAutomation.Hub.Settings.group_off?(group.key, site_id),
        starts_keys?: MishkaAutomation.Hub.Settings.key_defaults(site_id).group == group.key,
        tools: Enum.map(held, &here/1),
        listed: nil
      },
      user
    )
  end

  defp made(user, key, site) do
    case read_made(user, key, site) do
      {:ok, %HubMcp{} = mcp} ->
        offered =
          mcp.site_id |> Catalog.library() |> Catalog.seen_by(user) |> Map.new(&{&1.name, &1})

        {group, names} = held(mcp, user)

        {:ok,
         view(
           %{
             key: mcp.key,
             path: mcp.key,
             name: mcp.name,
             summary: mcp.summary,
             built_in?: false,
             group: listed_as(group, names, mcp.site_id),
             record: mcp,
             site_id: mcp.site_id,
             access: mcp.access,
             reads_only: mcp.reads_only,
             paused?: not is_nil(mcp.paused_at),
             closed?: closed?(mcp),
             off?: false,
             starts_keys?: false,
             tools: picks(%{mcp | tools: names}, offered),
             listed: mcp.listed
           },
           user
         )}

      _not_here ->
        {:error, :not_found}
    end
  end

  # A made MCP's group as it really lists its picks (`Full.as_listed/3`): over the budget a full
  # one names only the fixed tools, so its page draws it as searched. The CMS's own picks are
  # measured, no query; an outside server's are not read for it.
  defp listed_as(nil, _picks, _site_id), do: nil

  defp listed_as(group, picks, site_id) do
    picks = MapSet.new(picks)
    Full.as_listed(group, Enum.filter(Catalog.tools(), &MapSet.member?(picks, &1.name)), site_id)
  end

  @doc """
  Answers `{group, names}` for a made MCP: its catalogue group, and every tool name its row, its
  page and the key form count for `viewer` (`MishkaAutomation.Hub.Catalog.made_names/2`), so all
  three agree with what an agent on it is offered. The catalogue in memory, no query.
  """
  @spec held(HubMcp.t(), map() | nil) :: {Group.t() | nil, [String.t()]}
  def held(%HubMcp{} = mcp, viewer) do
    case Catalog.made_group(mcp) do
      nil ->
        {nil, mcp.tools}

      group ->
        tools = Catalog.tools() |> Catalog.on_site(mcp.site_id) |> Catalog.seen_by(viewer)
        {group, Catalog.made_names(group, tools)}
    end
  end

  @doc """
  What the "Made here" row of `mcp` says for `viewer`: how many tools it holds (`held/2`) and how
  they are sent (`:search` or `:full`, `MishkaAutomation.Hub.Protocol.Full.as_listed/3`). No query.
  """
  @spec reach(HubMcp.t(), map() | nil) :: %{tools: non_neg_integer(), mode: :search | :full}
  def reach(%HubMcp{} = mcp, viewer) do
    {group, names} = held(mcp, viewer)

    mode =
      case listed_as(group, names, mcp.site_id) do
        %Group{mode: mode} -> mode
        nil -> HubMcp.mode(names)
      end

    %{tools: length(names), mode: mode}
  end

  @doc """
  Whether `mcp` is open to anyone on a site a master closed to MCPs without sign-in: its address
  answers 404 to everyone until a master opens the site again. No query (the settings memory).
  """
  @spec closed?(HubMcp.t() | map()) :: boolean()
  def closed?(%{access: :open, site_id: site_id}), do: Open.closed?(site_id)
  def closed?(_mcp), do: false

  defp read_made(%{site_id: nil} = user, key, site) do
    read =
      HubMcp
      |> Ash.Query.for_read(:master_get, %{}, actor: user)
      |> Ash.Query.filter(key == ^key)
      |> on_site(site)
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.Query.load([:made_by, :site])
      |> Ash.Query.limit(1)
      |> Ash.read_one()

    with {:ok, %HubMcp{} = mcp} <- read do
      Ash.load(mcp, :listed, actor: user, tenant: mcp.site_id)
    end
  end

  defp read_made(user, key, _site) do
    HubMcp
    |> Ash.Query.for_read(:read, %{}, actor: user, tenant: user.site_id)
    |> Ash.Query.filter(key == ^key)
    |> Ash.Query.load([:listed, :made_by])
    |> Ash.read_one()
  end

  defp on_site(query, site) when is_binary(site) and byte_size(site) == 36,
    do: Ash.Query.filter(query, site_id == ^site)

  defp on_site(query, _site), do: query

  # An open MCP's picks say whether a stranger may still call each (`Open.offer/1`, no query).
  defp picks(%HubMcp{access: :open, site_id: site_id, tools: tools}, offered) do
    {open, _held} = Open.offer(site_id)
    open = MapSet.new(open, & &1.name)
    Enum.map(tools, &(&1 |> picked(offered) |> Map.put(:open?, MapSet.member?(open, &1))))
  end

  defp picks(%HubMcp{tools: tools}, offered),
    do: Enum.map(tools, &(&1 |> picked(offered) |> Map.put(:open?, true)))

  defp picked(name, offered) do
    case Map.get(offered, name) do
      nil ->
        %{
          name: name,
          summary: nil,
          source: nil,
          risk: nil,
          needs: [],
          default: :ask,
          here?: false
        }

      tool ->
        here(tool)
    end
  end

  @row [
    :name,
    :summary,
    :source,
    :risk,
    :default,
    :claim,
    :resource,
    :action,
    :rule,
    :rule_when,
    :rule_on,
    :alone_when
  ]

  defp here(tool),
    do: tool |> Map.take(@row) |> Map.merge(%{needs: tool.needs || [], here?: true})

  defp view(%{} = fields, user) do
    {:ok, numbers} = user |> Numbers.scope(fields.site_id) |> Numbers.by_group([fields.key])
    Map.put(fields, :numbers, Map.get(numbers, fields.key, %{keys: nil, people: nil, calls: nil}))
  end

  defp words(text), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", text)

  @doc "How many of `view`'s tools no extension or outside server offers on its site now."
  @spec gone(t()) :: non_neg_integer()
  def gone(%{tools: tools}), do: Enum.count(tools, &(not &1.here?))

  @doc "How many of `view`'s tools only read, and how many change something, of those here now."
  @spec risks(t()) :: %{reads: non_neg_integer(), changes: non_neg_integer()}
  def risks(%{tools: tools}) do
    here = Enum.filter(tools, & &1.here?)
    reads = Enum.count(here, &(&1.risk == :read))
    %{reads: reads, changes: length(here) - reads}
  end

  @typedoc """
  Whether one person gets one tool on the MCP: `gets` is `:yes`, `:asks` (in their list, a person
  answers a card first) or `:no`, and `why` the reason: `:held` (its permission is held), `:asks`,
  `:not_here` (nothing offers it on the site now), `:paused` (the MCP is paused, so nobody gets
  its tools until it is resumed), `:off` (the site turned it off or set it to Never), `:may_not_use` (the person may not use this MCP at all), `:reads_only` (the MCP only
  reads), `:staff_only` (it is for staff and they are not) or `{:needs, names}`.
  """
  @type got :: %{name: String.t(), gets: :yes | :asks | :no, why: atom() | {:needs, [String.t()]}}

  @doc """
  The people of every site who have a live key or sign-in on the MCP of `view`, for a `master` on All sites:
  each once a site, as `users/1` counts them, with the site's `id` and `name` (`site`), by site and email.
  `limit` of them, `more?` when others follow, and only the site `of_site` when it is given. Three reads and
  the sites' names, whatever the number of sites.
  """
  @spec users_everywhere(t(), map(), pos_integer(), String.t() | nil) :: %{
          users: [map()],
          more?: boolean()
        }
  def users_everywhere(%{key: key}, %{site_id: nil} = master, limit, of_site \\ nil) do
    live = key |> live_clients(master) |> of_site(of_site)

    found =
      live
      |> Ash.Query.distinct([:site_id, :user_id])
      |> Ash.Query.select([:id, :site_id, :user_id])
      |> Ash.Query.load(site: [:name])
      |> Ash.Query.sort([{"site.name", :asc}, {"user.email", :asc}, {:id, :asc}])
      |> Ash.Query.limit(limit + 1)
      |> Ash.read!(actor: master, authorize?: false)

    shown = Enum.take(found, limit)
    people = shown |> Enum.map(& &1.user_id) |> people_of()
    held = held_by(live, shown, master)

    users =
      for %{user_id: user_id, site_id: site_id} = one <- shown, user = people[user_id] do
        clients = Map.get(held, {site_id, user_id}, [])

        %{
          user: user,
          site: %{id: site_id, name: one.site.name},
          keys: length(clients),
          last_used_at: last_used(clients)
        }
      end

    %{users: users, more?: length(found) > limit}
  end

  defp live_clients(key, master) do
    HubClient
    |> Ash.Query.for_read(:master_of_calls, %{}, actor: master, authorize?: false)
    |> Ash.Query.filter(group == ^key and is_nil(revoked_at) and ends_at > now())
  end

  defp of_site(query, nil), do: query
  defp of_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp held_by(_live, [], _master), do: %{}

  defp held_by(live, shown, master) do
    sites = shown |> Enum.map(& &1.site_id) |> Enum.uniq()

    live
    |> Ash.Query.filter(site_id in ^sites and user_id in ^Enum.map(shown, & &1.user_id))
    |> Ash.Query.select([:site_id, :user_id, :last_used_at])
    |> Ash.read!(actor: master, authorize?: false)
    |> Enum.group_by(&{&1.site_id, &1.user_id})
  end

  defp last_used(clients) do
    case clients |> Enum.map(& &1.last_used_at) |> Enum.reject(&is_nil/1) do
      [] -> nil
      used -> Enum.max(used, DateTime)
    end
  end

  @doc """
  The people "What I get" offers on `view`: those on its list for an MCP of listed people, else
  the people on its live keys and sign-ins, at most `limit`, by email. The list, then its people
  with no tenant, so a master on it is among them; none on All sites, where a master picks a site first.
  """
  @spec people(t(), pos_integer()) :: [User.t()]
  def people(view, limit \\ 8)
  def people(%{site_id: nil}, _limit), do: []

  def people(%{access: :people, record: %HubMcp{id: id}, site_id: site_id}, limit) do
    HubMcpPerson
    |> Ash.Query.filter(mcp_id == ^id)
    |> Ash.Query.select([:user_id])
    |> Ash.Query.limit(limit)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.user_id)
    |> people_of()
    |> Map.values()
    |> Enum.sort_by(&to_string(&1.email))
  end

  def people(view, limit), do: view |> users() |> Enum.map(& &1.user) |> Enum.take(limit)

  @doc """
  Who has a live key or sign-in on `view` (not revoked, not ended), each once with how many they
  hold and when they last used it, with a key that is over by now too, by email: one read of the
  clients and one of their people
  with no tenant (a master's key counts as the badge counts it, `MishkaAutomation.Hub.Numbers`),
  none on All sites, where `users_everywhere/4` reads them.
  """
  @spec users(t()) :: [
          %{user: User.t(), keys: pos_integer(), last_used_at: DateTime.t() | nil}
        ]
  def users(%{site_id: nil}), do: []

  def users(%{key: key, site_id: site_id}) do
    now = DateTime.utc_now()

    by_person =
      HubClient
      |> Ash.Query.filter(group == ^key)
      |> Ash.Query.select([:user_id, :last_used_at, :revoked_at, :ends_at])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.group_by(& &1.user_id)
      |> Map.filter(fn {_user_id, clients} -> Enum.any?(clients, &live?(&1, now)) end)

    people = by_person |> Map.keys() |> people_of()

    by_person
    |> Enum.filter(fn {user_id, _clients} -> Map.has_key?(people, user_id) end)
    |> Enum.map(fn {user_id, clients} ->
      %{
        user: Map.fetch!(people, user_id),
        keys: Enum.count(clients, &live?(&1, now)),
        last_used_at: last_used(clients)
      }
    end)
    |> Enum.sort_by(&to_string(&1.user.email))
  end

  defp live?(%{revoked_at: revoked_at, ends_at: ends_at}, now),
    do: is_nil(revoked_at) and DateTime.after?(ends_at, now)

  # One read of the people of `user_ids` with no tenant, by id: a master belongs to no site, so a
  # read on the site's tenant would leave out a master's key and sign-in.
  defp people_of([]), do: %{}

  defp people_of(user_ids) do
    User
    |> Ash.Query.filter(id in ^Enum.uniq(user_ids))
    |> Ash.read!(tenant: nil, authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  @doc """
  What `person` gets of each of `view`'s tools, as the hub works it out on a call of a key that
  may change things (`t:got/0`): one read of the person's permissions, and the MCP's list once.
  """
  @spec what_gets(t(), User.t()) :: [got()]
  def what_gets(%{site_id: site_id} = view, %User{} = person) when is_binary(site_id) do
    person = Ash.load!(person, [permissions: [:name]], tenant: nil, authorize?: false)

    {:ok, caller} =
      Caller.builder(%{
        user: person,
        site_id: site_id,
        group: view.key,
        tool_group: view.group,
        read_only: false
      })

    allowed? =
      is_struct(view.group, Group) and not view.paused? and Auth.may_use?(caller, view.group)

    got = (allowed? && MapSet.new(Catalog.for(caller, view.key), & &1.name)) || MapSet.new()

    choices = %{
      policies: StandIns.tool_policies(site_id),
      off: StandIns.tools_off(site_id),
      staff?: Caller.staff?(caller),
      allowed?: allowed?,
      paused?: view.paused?,
      person: person
    }

    Enum.map(view.tools, &got(&1, view, got, choices))
  end

  def what_gets(view, _person),
    do: Enum.map(view.tools, &%{name: &1.name, gets: :no, why: :not_here})

  defp got(tool, view, got, choices) do
    cond do
      MapSet.member?(got, tool.name) and
          StandIns.policy_of(tool, choices.policies) == :ask ->
        %{name: tool.name, gets: :asks, why: :asks}

      MapSet.member?(got, tool.name) ->
        %{name: tool.name, gets: :yes, why: :held}

      true ->
        %{name: tool.name, gets: :no, why: why_not(tool, view, choices)}
    end
  end

  defp why_not(%{here?: false}, _view, _choices), do: :not_here
  defp why_not(_tool, _view, %{paused?: true}), do: :paused
  defp why_not(_tool, _view, %{allowed?: false}), do: :may_not_use

  defp why_not(tool, view, choices) do
    cond do
      MapSet.member?(choices.off, tool.name) or Map.get(choices.policies, tool.name) == :never ->
        :off

      view.reads_only and tool.risk != :read ->
        :reads_only

      not choices.staff? ->
        :staff_only

      true ->
        {:needs, tool |> Tools.asked_for() |> missing(choices.person)}
    end
  end

  defp missing(needs, person) do
    Enum.reject(needs, fn need ->
      MishkaCmsCore.Accounts.Checks.AccessPermissions.match?(person, %{}, permissions: [need])
    end)
  end
end
