# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Auth do
  @moduledoc """
  Who is calling the MCP hub (#172): `caller/2` turns a request's `Authorization: Bearer <key>`
  into a `MishkaAutomation.Hub.Caller`, or refuses it.

  The site is the one the request's host names (`conn.assigns.current_site`, from the core's
  `SiteLookupPlug`). The key must be a live `MishkaAutomation.HubClient` of that site, for the
  group the address names (`/mcp/<group>`), acting as a person who is still of that site (or a
  master) and, for a group open to staff, still staff (`MishkaAutomation.Hub.Caller.staff?/1`).
  What that person may do after that is asked again on every call, from what they hold then: a
  permission taken away closes its tools at once.

  ## Refusals

    * `{:error, :closed}`: the site has no hub: no site, Automation not installed, switched off in
      the installer or by its own switch. The server answers `404`.
    * `{:error, :unauthorized}`: no key, a malformed one, an unknown one, one revoked, ended, of
      another site, of another group, or whose person left the site or lost staff. All the same
      refusal, so a caller learns nothing about which keys exist. The server answers `401`.
    * `{:error, {:slow_down, ms}}`: the address already failed #{10} times in this minute; it may try
      again in `ms` milliseconds, and nothing is read until then. The server answers `429`.

  Each failure counts against the address (an IPv6 client by its /64) in the core's
  `MishkaCmsCore.Runtime.States.RateLimitState`, under `"hub:sign_in:<site id>:<address>"`.

  ## Cost

  A refusal before the key's shape is right reads nothing. A good key is one read of the client
  with its person and their permissions (`HubClient :by_digest`, by the unique digest), and once a
  minute at most one write of `last_used_at`. The key itself is never logged, kept or sent on.

  ## Telemetry

  `[:mishka_cms, :automation_hub, :sign_in]` (`event/0`) after each answer, with the measurement
  `:count` (`1`) and the metadata `:site_id`, `:outcome` (`:ok`, `:closed`, `:unauthorized`,
  `:slow_down`), `:client_id` and `:user_id` (nil unless `:ok`).
  """

  import Plug.Conn, only: [get_req_header: 2]

  alias MishkaAutomation.Hub.{Caller, Catalog, Group, Key}
  alias MishkaAutomation.HubClient
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @app :mishka_automation
  @event [:mishka_cms, :automation_hub, :sign_in]
  @failures 10
  @window :timer.minutes(1)
  @touch_every 60

  @type refusal :: :closed | :unauthorized | {:slow_down, pos_integer()}

  @doc "The telemetry event of each sign-in answer, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "How many failed sign-ins an address may have in a minute before it waits."
  @spec failures() :: pos_integer()
  def failures, do: @failures

  @doc """
  Whether `site_id` has the MCP hub: Automation installed and switched on, in the installer and by
  its own switch (`MishkaAutomation.Settings.Switch`). Read from the settings cache.
  """
  @spec open?(String.t()) :: boolean()
  def open?(site_id) when is_binary(site_id),
    do:
      Extensions.installed?(site_id, @app) and Extensions.active?(site_id, @app) and
        MishkaAutomation.Settings.Switch.on?(site_id)

  @doc "The caller of `conn` on the tool group `group`, see the moduledoc."
  @spec caller(Plug.Conn.t(), String.t()) :: {:ok, Caller.t()} | {:error, refusal()}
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

    with true <- open?(site_id) || {:error, :closed},
         :ok <- not_slowed(key) do
      conn |> signed_in(site_id, group) |> counted(key)
    end
  end

  defp signed_in(conn, site_id, group) do
    with {:ok, token} <- bearer(conn),
         %Group{} = group <- Catalog.group(group),
         {:ok, %HubClient{} = client} <-
           Ash.read_one(
             HubClient
             |> Ash.Query.for_read(:by_digest, %{digest: Key.digest(token)}, authorize?: false)
             |> Ash.Query.load(user: [permissions: [:name]])
           ),
         true <- live?(client, site_id, group.key),
         {:ok, caller} <- built(client, group),
         true <- group.open_to == :site_user or Caller.staff?(caller) do
      touch(client)
      {:ok, caller}
    else
      _refused -> {:error, :unauthorized}
    end
  end

  defp bearer(conn) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         token = String.trim(token),
         true <- Key.key?(token) do
      {:ok, token}
    else
      _no_key -> :error
    end
  end

  defp live?(client, site_id, group) do
    client.site_id == site_id and client.group == group and is_nil(client.revoked_at) and
      DateTime.after?(client.ends_at, DateTime.utc_now()) and person_of?(client.user, site_id)
  end

  defp person_of?(%{site_id: nil}, _site_id), do: true
  defp person_of?(%{site_id: site_id}, site_id), do: true
  defp person_of?(_user, _site_id), do: false

  defp built(client, group) do
    Caller.builder(%{
      user: client.user,
      site_id: client.site_id,
      client_id: client.id,
      client_name: client.name,
      group: group.key,
      read_only: client.read_only,
      calls_a_minute: client.calls_a_minute
    })
  end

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

  defp not_slowed(key) do
    case RateLimitState.get(key, @window) >= @failures do
      true -> {:error, {:slow_down, wait(key)}}
      false -> :ok
    end
  end

  defp wait(key),
    do: max(RateLimitState.expires_at(key, @window) - System.system_time(:millisecond), 1)

  defp counted({:ok, caller}, _key), do: {:ok, caller}

  defp counted({:error, :unauthorized} = refused, key) do
    RateLimitState.hit(key, @window, @failures)
    refused
  end

  defp limit_key(conn, site_id), do: "hub:sign_in:#{site_id}:#{address(conn.remote_ip)}"

  defp address({0, 0, 0, 0, 0, 0xFFFF, _, _} = mapped),
    do: mapped |> :inet.ipv4_mapped_ipv6_address() |> address()

  defp address({a, b, c, d, _, _, _, _}), do: "#{:inet.ntoa({a, b, c, d, 0, 0, 0, 0})}/64"
  defp address({_, _, _, _} = ipv4), do: ipv4 |> :inet.ntoa() |> to_string()
  defp address(_unknown), do: "unknown"

  defp told(result, site) do
    {outcome, client_id, user_id} =
      case result do
        {:ok, caller} -> {:ok, caller.client_id, caller.user.id}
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
