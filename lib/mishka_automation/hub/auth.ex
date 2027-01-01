# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Auth do
  @moduledoc """
  Who is calling the MCP hub (#172): `caller/2` turns a request's `Authorization: Bearer <token>`
  into a `MishkaAutomation.Hub.Caller`, or refuses it.

  The site is the one the request's host names (`conn.assigns.current_site`, from the core's
  `SiteLookupPlug`). The token is handed to the ways of signing in on `"hub:sign_ins"`, as
  `%{token: token, site_id: site_id, group: %MishkaAutomation.Hub.Group{}, client: nil}`; the
  first that knows the token's shape sets `client` to its `MishkaAutomation.HubClient`, loaded with
  `loads/0`, or leaves it nil to refuse it, and halts. Automation ships three:
  `MishkaAutomation.Hooks.HubKeySignIn` (an access key, priority 10),
  `MishkaAutomation.Hooks.CodingTaskSignIn` (the token of one coding task, #24, priority 12) and
  `MishkaAutomation.Hooks.HubOAuthSignIn` (an agent's OAuth token, #175, priority 20).

  Whichever way it came, the client must then be live, of that site, for the group the address
  names (`/mcp/<group>`), acting as a person who is still of that site (or a master), and the
  person must still be allowed the group (`may_use?/2`):

    * a group open to staff: a master, or anyone who holds something under `admin:dashboard`
      (`MishkaAutomation.Hub.Caller.staff?/1`);
    * a group open to site users (#176): staff, or anyone when the site lets its users in and
      opened that group to them (`MishkaAutomation.Hub.Settings.open_to_site_users?/2`, off by
      default);
    * an MCP the site made (`MishkaAutomation.HubMcp`, #188) by its `access`: `staff` as above;
      `everyone`, staff or anyone of the site while it lets its users in; `people`, a master, or
      a person on its list (`MishkaAutomation.HubMcpPerson`, one read a request) who is staff or
      whom the site lets in. A person who is not staff only ever reads, and only the tools open
      to site users (`MishkaAutomation.Hub.Catalog`). An open MCP (`open`, #188 stage 7) takes no
      one's key or sign-in: the door serves it to nobody (`MishkaAutomation.Hub.Open`) and never
      reads a token there.

  A key a manager made to act as another person (`MishkaAutomation.Resources.Validations.HubActsAs`)
  keeps that rule on every sign-in, not only when it was made: its maker must still exist, be of
  the site (or a master), hold the hub's manage area, and hold everything the person holds now
  (`MishkaCmsCore.Accounts.Checks.AccessPermissions.beyond/2`). A maker who lost the area, left,
  or whose person was given more, has a key that signs in no more; rotating it gives nothing that
  works. One more read, of the maker, only for such a key.

  What that person may do after that is asked again on every call, from what they hold then: a
  permission taken away closes its tools at once.

  ## Refusals

    * `{:error, :closed}`: the site has no hub: no site, Automation not installed, switched off in
      the installer or by its own switch. The server answers `404`.
    * `{:error, :unauthorized}`: no token, a malformed one, an unknown one, one revoked, ended,
      expired, of another site, of another group, or whose person left the site, lost staff or was
      closed out by the site's settings, or a key whose maker may no longer let it act as its
      person. All the same
      refusal, so a caller learns nothing about which keys exist. The server answers `401`.
    * `{:error, {:slow_down, ms}}`: the address already failed #{10} times in this minute and
      sent no good token now; it may try again in `ms` milliseconds. The server answers `429`. A
      good key or token from that address still signs in, so one agent with a bad key behind a
      shared address (an office, a CI network) never locks the others out; guessing a key of 32
      random bytes is hopeless anyway, and every bad try is still refused and told to wait. The
      limit stays here rather than in `ash_rate_limiter`, which counts every run of an action,
      good or bad, and refuses before it (ADR 0034).

  Each failure counts against the address (an IPv6 client by its /64) in the core's
  `MishkaCmsCore.Runtime.States.RateLimitState`, under `"hub:sign_in:<site id>:<address>"`.

  ## Cost

  A refusal before the token's shape is right reads nothing, and so does a key whose checksum is
  wrong (`ash_authentication`'s `api_key` strategy checks its CRC32 first). A good key is four
  reads, each by a key: its `MishkaAutomation.HubKey` row by primary key, its client, its person
  and their permissions (`HubClient :sign_in_with_api_key`, ADR 0034); a well-formed key that
  names no live row is one read. A good
  OAuth token the same one read by its sign-in (and on its first call one write more). Once a
  minute at most one write of `last_used_at`. A key or sign-in found by its token but refused
  (revoked, ended, its person no longer allowed) writes one refused row of the call log, at most
  once a minute a client (`MishkaAutomation.Hub.Call.refused_at_door/3`), and reads nothing more;
  an unknown token writes nothing. The token itself is never logged, kept or sent on.

  ## Telemetry

  `[:mishka_cms, :automation_hub, :sign_in]` (`event/0`) after each answer, with the measurement
  `:count` (`1`) and the metadata `:site_id`, `:outcome` (`:ok`, `:closed`, `:unauthorized`,
  `:slow_down`), `:client_id` and `:user_id` (nil unless `:ok`).
  """

  import Ash.Expr, only: [expr: 1]
  import Plug.Conn, only: [get_req_header: 2]

  require Ash.Query

  alias MishkaAutomation.Events
  alias MishkaAutomation.Hooks.CodingTaskSignIn
  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Group, Settings}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.{HubClient, HubMcpPerson}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.RateLimitState
  alias MishkaInstaller.Event.Hook

  @app :mishka_automation
  @event [:mishka_cms, :automation_hub, :sign_in]
  @failures 10
  @window :timer.minutes(1)
  @touch_every 60
  @longest 8192
  @staff_wildcards ["*", "admin:*"]
  @staff_under "admin:dashboard:%"

  @type refusal :: :closed | :unauthorized | {:slow_down, pos_integer()}

  @doc "The telemetry event of each sign-in answer, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "What a way of signing in loads on the `MishkaAutomation.HubClient` it answers."
  @spec loads() :: list()
  def loads, do: HubClient.sign_in_loads()

  @doc """
  Whether `caller`'s person may use `group` on the caller's site, see the moduledoc. Asked on every
  sign-in, and by the consent page before an agent is approved.
  """
  @spec may_use?(Caller.t(), Group.t()) :: boolean()
  def may_use?(%Caller{} = caller, %Group{} = group), do: is_nil(refusal(caller, group))

  @doc """
  Why `caller`'s person may not use `group`, or nil when they may (`may_use?/2` asks this, with
  the same reads):

    * `:open`: an open MCP, which takes no one's key or sign-in;
    * `:not_staff`: the group is for staff and they are not;
    * `:not_listed`: an MCP of `people` whose list does not hold them;
    * `:site_users_off`: they are not staff and the site keeps its users out of the group.

  The key form names the cause and the way out from it
  (`MishkaAutomation.Resources.Validations.HubGroup`).
  """
  @spec refusal(Caller.t(), Group.t()) :: nil | :open | :not_staff | :not_listed | :site_users_off
  def refusal(%Caller{} = caller, %Group{} = group), do: refusal(caller, group, :read)

  @doc """
  `refusal/2` with the MCPs the caller's person is on already known: `listed` is a `MapSet` of
  `MishkaAutomation.HubMcp` ids (one read of their `MishkaAutomation.HubMcpPerson` rows for a whole
  list of MCPs), or `:read` to read the one row `refusal/2` reads. The person page asks it for each
  MCP of its list (`MishkaAutomation.Hub.Numbers.person_on/3`).
  """
  @spec refusal(Caller.t(), Group.t(), MapSet.t() | :read) ::
          nil | :open | :not_staff | :not_listed | :site_users_off
  def refusal(%Caller{}, %Group{access: :open}, _listed), do: :open
  def refusal(%Caller{open: true}, %Group{}, _listed), do: :open
  def refusal(%Caller{} = caller, %Group{access: :staff}, _listed), do: staff_only(caller)
  def refusal(%Caller{user: %{site_id: nil}}, %Group{access: :people}, _listed), do: nil

  def refusal(%Caller{} = caller, %Group{access: :people} = group, listed) do
    case listed?(caller, group, listed) do
      true -> site_user_refusal(caller, group)
      false -> :not_listed
    end
  end

  def refusal(%Caller{} = caller, %Group{open_to: :site_user} = group, _listed),
    do: site_user_refusal(caller, group)

  def refusal(%Caller{} = caller, %Group{}, _listed), do: staff_only(caller)

  defp staff_only(caller) do
    case Caller.staff?(caller) do
      true -> nil
      false -> :not_staff
    end
  end

  defp site_user_refusal(caller, group) do
    case Caller.staff?(caller) or Settings.open_to_site_users?(caller.site_id, group) do
      true -> nil
      false -> :site_users_off
    end
  end

  @doc """
  Whether the door would still take `person` (with their permissions' names) on `site_id` for the
  group `key`: their account is there, of that site or a master's, and may use the group
  (`may_use?/2`). A group that is paused or off says nothing of the person, so they may.
  """
  @spec may_act?(User.t() | nil, String.t(), String.t()) :: boolean()
  def may_act?(nil, _site_id, _key), do: false

  def may_act?(person, site_id, key) do
    with true <- person_of?(person, site_id),
         %Group{} = group <- Catalog.group(site_id, key),
         {:ok, caller} <- Caller.builder(%{user: person, site_id: site_id, group: key}) do
      refusal(caller, group) not in [:not_staff, :not_listed, :site_users_off]
    else
      false -> false
      _no_group -> true
    end
  end

  @doc """
  The people of `query` (`MishkaCmsCore.Accounts.User`, read with no tenant) who may use the MCP
  `group` that `site_id` made, as `refusal/2` answers for each, in the query's own filter: one
  read, the list of an MCP of `people` and the permissions inside it. Masters, who always may,
  are among them only when `masters?` (a master names a master; a site admin never does). The key
  form's "It acts as" offers them (`MishkaAutomationWeb.Pickers.key_people/2`).
  """
  @spec who_may_use(Ash.Query.t(), Group.t(), String.t(), boolean()) :: Ash.Query.t()
  def who_may_use(query, %Group{access: :open}, _site_id, _masters?),
    do: Ash.Query.filter(query, false)

  def who_may_use(query, %Group{access: :staff}, site_id, masters?),
    do: Ash.Query.filter(query, (^masters? and is_nil(site_id)) or ^staff_of(site_id))

  def who_may_use(query, %Group{access: :people, mcp_id: mcp_id} = group, site_id, masters?) do
    listed =
      expr(
        exists(
          HubMcpPerson,
          site_id == ^site_id and mcp_id == ^mcp_id and user_id == parent(id)
        )
      )

    Ash.Query.filter(
      query,
      (^masters? and is_nil(site_id)) or (^listed and ^site_user_of(site_id, group))
    )
  end

  def who_may_use(query, %Group{open_to: :site_user} = group, site_id, masters?),
    do: Ash.Query.filter(query, (^masters? and is_nil(site_id)) or ^site_user_of(site_id, group))

  def who_may_use(query, %Group{}, site_id, masters?),
    do: Ash.Query.filter(query, (^masters? and is_nil(site_id)) or ^staff_of(site_id))

  @doc """
  The MCPs of `query` (`MishkaAutomation.HubMcp`, read on `site_id`) that `user` may use, as
  `refusal/2` answers for each: the inverse of `who_may_use/4`, in the query's own filter, so a
  person's list of MCPs is one read. A master may use every one but those open to anyone; staff
  of the site those of staff, of everyone and of `people` that list them; a user of the site
  those of everyone and of `people` that list them when the site lets its users in, else none;
  anyone of another site none. Paused ones are not left out: a list says they are paused. The
  person page's "MCPs they may use" reads it (`MishkaAutomation.HubMcp` `:hub_list` with a `person`).
  """
  @spec mcps_for(Ash.Query.t() | module(), map() | nil, String.t() | nil) :: Ash.Query.t()
  def mcps_for(query, user, site_id), do: Ash.Query.filter(query, ^mcps_filter(user, site_id))

  @doc """
  `mcps_for/3`'s filter as an expression on `MishkaAutomation.HubMcp`, for a read that adds its
  own rows to it (`MishkaAutomation.Resources.Preparations.HubMcpForPerson` adds the lists a
  person waits on).
  """
  @spec mcps_filter(map(), String.t() | nil) :: Ash.Expr.t()
  def mcps_filter(%{site_id: nil}, _site_id), do: expr(access != :open)

  def mcps_filter(%{id: user_id, site_id: site_id} = user, site_id) do
    listed = expr(access == :people and exists(people, user_id == ^user_id))

    case {Caller.staff_of?(user, site_id), Settings.site_users?(site_id)} do
      {true, _site_users?} -> expr(access in [:staff, :everyone] or ^listed)
      {false, true} -> expr(access == :everyone or ^listed)
      {false, false} -> expr(false)
    end
  end

  def mcps_filter(_user, _site_id), do: expr(false)

  @doc """
  The built-in MCPs (the groups in code, `MishkaAutomation.Hub.Catalog.groups/1`) that `user` may
  use on `site_id`, as `refusal/2` answers for each, those the site turned off left out
  (`MishkaAutomation.Hub.Settings.group_off?/2`). No query: they come from permissions and the
  site's switches, never from a list.
  """
  @spec groups_for(map(), String.t()) :: [Group.t()]
  def groups_for(%{} = user, site_id) when is_binary(site_id) do
    for %Group{mcp_id: nil, key: key} = group <- Catalog.groups(),
        not Settings.group_off?(key, site_id),
        {:ok, caller} <- [Caller.builder(%{user: user, site_id: site_id, group: key})],
        Caller.on_own_site?(caller),
        is_nil(refusal(caller, group, MapSet.new())),
        do: group
  end

  @doc "`query` of users, held to the masters and the staff of `site_id` (`MishkaAutomation.Hub.Caller.staff_of?/2`)."
  @spec staff(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def staff(query, site_id),
    do: Ash.Query.filter(query, is_nil(site_id) or ^staff_of(site_id))

  defp staff_of(site_id) do
    expr(
      site_id == ^site_id and
        exists(permissions, name in ^@staff_wildcards or like(name, ^@staff_under))
    )
  end

  defp site_user_of(site_id, group) do
    case Settings.open_to_site_users?(site_id, group) do
      true -> expr(site_id == ^site_id)
      false -> staff_of(site_id)
    end
  end

  # One read: the caller's person on the made MCP's list (`MishkaAutomation.HubMcpPerson`), or
  # none when the MCPs they are on are known.
  defp listed?(_caller, %Group{mcp_id: mcp_id}, %MapSet{} = listed) when is_binary(mcp_id),
    do: MapSet.member?(listed, mcp_id)

  defp listed?(%Caller{user: %{id: user_id}, site_id: site_id}, %Group{mcp_id: mcp_id}, :read)
       when is_binary(mcp_id) do
    HubMcpPerson
    |> Ash.Query.filter(mcp_id == ^mcp_id and user_id == ^user_id)
    |> Ash.exists?(authorize?: false, tenant: site_id)
  end

  defp listed?(_caller, _group, _listed), do: false

  @doc "How many failed sign-ins an address may have in a minute before it waits."
  @spec failures() :: pos_integer()
  def failures, do: @failures

  @doc """
  Whether `site_id` has the MCP hub: Automation installed and switched on, in the installer and by
  its own switch (`MishkaAutomation.Settings.Switch`), so `closed_reason/1` is nil. Read from the
  settings cache.
  """
  @spec open?(String.t()) :: boolean()
  def open?(site_id) when is_binary(site_id), do: closed_reason(site_id) == nil

  @doc """
  Why `site_id` has no MCP hub, or nil when it has one (`open?/1`): `:not_installed` (Automation
  is not set up there), `:off` (the installer switched it off) or `:switched_off` (its own switch,
  `MishkaAutomation.Settings.Switch`, is off). The hub page says it and offers no New key or New
  MCP on such a site; its door answers 404. Read from the settings cache, no query.
  """
  @spec closed_reason(String.t()) :: nil | :not_installed | :off | :switched_off
  def closed_reason(site_id) when is_binary(site_id),
    do:
      closed_reason(
        Extensions.installed?(site_id, @app),
        Extensions.active?(site_id, @app),
        MishkaAutomation.Settings.Switch.on?(site_id)
      )

  defp closed_reason(false, _active, _switch), do: :not_installed
  defp closed_reason(true, false, _switch), do: :off
  defp closed_reason(true, true, false), do: :switched_off
  defp closed_reason(true, true, true), do: nil

  @doc """
  The caller of `conn` on the tool group `group`, see the moduledoc: the group the door read
  (`MishkaAutomation.Hub.Catalog.at/2`), or its address, read here on the request's site.
  """
  @spec caller(Plug.Conn.t(), Group.t() | String.t()) :: {:ok, Caller.t()} | {:error, refusal()}
  def caller(conn, group) do
    site = conn.assigns[:current_site]

    result =
      case site do
        %{id: site_id} when is_binary(site_id) -> on_site(conn, site_id, group)
        _no_site -> {:error, :closed}
      end

    told(result, site)
  end

  defp on_site(conn, site_id, group) do
    key = limit_key(conn, site_id)

    with true <- open?(site_id) || {:error, :closed} do
      conn |> signed_in(site_id, group) |> counted(key)
    end
  end

  defp signed_in(conn, site_id, group) do
    with {:ok, token} <- bearer(conn),
         %Group{key: key} = group <- group_on(site_id, group),
         %{client: %HubClient{site_id: ^site_id, group: ^key} = client} <-
           Hook.call(Events.hub_sign_ins(), %{
             token: token,
             site_id: site_id,
             group: group,
             client: nil
           }),
         {:ok, caller} <- known(caller_of(client, group), conn, client) do
      touch(client)
      {:ok, caller}
    else
      _refused -> {:error, :unauthorized}
    end
  end

  defp known({:ok, _caller} = signed_in, _conn, _client), do: signed_in

  defp known(refused, conn, client) do
    Call.refused_at_door(client, why(client), asked(conn))
    refused
  end

  defp why(%HubClient{revoked_at: %DateTime{}}), do: "revoked"

  defp why(%HubClient{ends_at: ends_at}) do
    case DateTime.after?(ends_at, DateTime.utc_now()) do
      true -> "not_allowed"
      false -> "ended"
    end
  end

  defp asked(%Plug.Conn{body_params: %{"method" => "tools/call", "params" => %{"name" => name}}})
       when is_binary(name),
       do: name

  defp asked(%Plug.Conn{body_params: %{"method" => method}}) when is_binary(method), do: method
  defp asked(_conn), do: "sign_in"

  defp group_on(_site_id, %Group{} = group), do: group
  defp group_on(site_id, path) when is_binary(path), do: Catalog.at(site_id, path)
  defp group_on(_site_id, _none), do: nil

  defp bearer(conn) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         token = String.trim(token),
         true <- token != "" and byte_size(token) <= @longest do
      {:ok, token}
    else
      _no_key -> :error
    end
  end

  @doc """
  The person `client` acts as, with their permissions' names, read as a sign-in reads them: by
  id, with no tenant, so a master is found as well as a person of the client's site (a read in the
  site's tenant finds no master). A client that already carries them (`loads/0`) reads nothing;
  `{:ok, nil}` when the account is gone.
  """
  @spec person(HubClient.t()) :: {:ok, User.t() | nil} | {:error, term()}
  def person(%HubClient{user: %User{permissions: permissions} = user}) when is_list(permissions),
    do: {:ok, user}

  def person(%HubClient{user_id: user_id}),
    do:
      Ash.get(User, user_id,
        load: [permissions: [:name]],
        authorize?: false,
        not_found_error?: false
      )

  @doc """
  The caller an agent with `client` is on the client's own site and tool group, as the hub signs
  it in after a way of signing in found the client: live (not revoked, not ended), acting as a
  person still of that site (or a master) who may still use the group (`may_use?/2`). Anything
  else is `{:error, :unauthorized}`; a failed read of the person is its own error.

  The one check behind both the door (`caller/2`) and every page that says what a client may
  call (`MishkaAutomation.Hub.Catalog.for/2` on this caller), so the two never disagree. Reads
  the person only when `client` does not carry them (`person/1`), and the client's group on its
  own site (`MishkaAutomation.Hub.Catalog.group/2`, one read for an MCP the site made) unless
  `group` is the one the door already read.
  """
  @spec caller_of(HubClient.t(), Group.t() | nil) ::
          {:ok, Caller.t()} | {:error, :unauthorized | term()}
  def caller_of(%HubClient{} = client, group \\ nil) do
    with %Group{} = group <-
           group || Catalog.group(client.site_id, client.group) || {:error, :unauthorized},
         true <- group.key == client.group || {:error, :unauthorized},
         {:ok, user} <- person(client),
         true <- live?(client, user) || {:error, :unauthorized},
         true <- maker_allows?(client, user) || {:error, :unauthorized},
         {:ok, caller} <- built(%{client | user: user}, group),
         true <- may_use?(caller, group) || {:error, :unauthorized} do
      {:ok, caller}
    end
  end

  @doc """
  Whether a live `client` signs in no more only because of its maker: they are gone, or may no
  longer make a key for its person. For the page that says why it stopped; the door never says it.
  """
  @spec maker_lost?(HubClient.t()) :: boolean()
  def maker_lost?(%HubClient{} = client) do
    case person(client) do
      {:ok, user} -> live?(client, user) and not maker_allows?(client, user)
      {:error, _error} -> false
    end
  end

  defp live?(client, user) do
    is_nil(client.revoked_at) and DateTime.after?(client.ends_at, DateTime.utc_now()) and
      person_of?(user, client.site_id)
  end

  defp maker_allows?(%HubClient{made_by_id: same, user_id: same}, _user) when is_binary(same),
    do: true

  defp maker_allows?(%HubClient{made_by_id: maker_id} = client, user) when is_binary(maker_id) do
    case Ash.get(User, maker_id,
           load: [permissions: [:name]],
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, %User{} = maker} ->
        person_of?(maker, client.site_id) and
          AccessPermissions.match?(maker, %{}, permissions: HubClient.manage()) and
          AccessPermissions.beyond(maker, Enum.map(user.permissions, & &1.name)) == []

      _gone ->
        false
    end
  end

  defp maker_allows?(_client, _user), do: false

  defp person_of?(%{site_id: nil}, _site_id), do: true
  defp person_of?(%{site_id: site_id}, site_id), do: true
  defp person_of?(_user, _site_id), do: false

  defp built(client, group) do
    Caller.builder(%{
      user: client.user,
      site_id: client.site_id,
      client_id: client.id,
      client_name: client.name,
      client_kind: client.kind,
      coding_task: client.__metadata__[:coding_task],
      client_app: client.app,
      group: group.key,
      tool_group: group |> Group.listed_as(client.list_mode) |> kept_to(client),
      read_only: client.read_only,
      live_alone: client.live_alone,
      rules: Kept.of_row({:key, client.id}),
      calls_a_minute: client.calls_a_minute
    })
  end

  # The agent of a runner has the tools of its one task, whatever else the group holds.
  defp kept_to(group, %{kind: :runner}), do: Group.only(group, CodingTaskSignIn.tools())
  defp kept_to(group, _client), do: group

  defp touch(%{last_used_at: last} = client) do
    case is_nil(last) or DateTime.diff(DateTime.utc_now(), last) >= @touch_every do
      true ->
        client
        |> Ash.Changeset.for_update(:touch, %{}, authorize?: false, tenant: client.site_id)
        |> Ash.update()

      false ->
        :ok
    end
  end

  defp slowed?(key), do: RateLimitState.get(key, @window) >= @failures

  defp wait(key),
    do: max(RateLimitState.expires_at(key, @window) - System.system_time(:millisecond), 1)

  defp counted({:ok, caller}, _key), do: {:ok, caller}

  defp counted({:error, :unauthorized} = refused, key) do
    case slowed?(key) do
      true ->
        {:error, {:slow_down, wait(key)}}

      false ->
        RateLimitState.hit(key, @window, @failures)
        refused
    end
  end

  defp limit_key(conn, site_id), do: "hub:sign_in:#{site_id}:#{address(conn)}"

  @doc """
  The address a request's failures are counted under: an IPv4 address as it is, an IPv6 one by
  its /64, so one client cannot spread its tries over its own block.
  """
  @spec address(Plug.Conn.t()) :: String.t()
  def address(%Plug.Conn{remote_ip: ip}), do: ip(ip)

  defp ip({0, 0, 0, 0, 0, 0xFFFF, _, _} = mapped),
    do: mapped |> :inet.ipv4_mapped_ipv6_address() |> ip()

  defp ip({a, b, c, d, _, _, _, _}), do: "#{:inet.ntoa({a, b, c, d, 0, 0, 0, 0})}/64"
  defp ip({_, _, _, _} = ipv4), do: ipv4 |> :inet.ntoa() |> to_string()
  defp ip(_unknown), do: "unknown"

  defp told(result, site) do
    {outcome, client_id, user_id} =
      case result do
        {:ok, caller} -> {:ok, caller.client_id, Caller.user_id(caller)}
        {:error, {:slow_down, _ms}} -> {:slow_down, nil, nil}
        {:error, reason} -> {reason, nil, nil}
      end

    :telemetry.execute(@event, %{count: 1}, %{
      site_id: site && site.id,
      outcome: outcome,
      client_id: client_id,
      user_id: user_id
    })

    result
  end
end
