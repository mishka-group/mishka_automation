# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OpenLimits do
  @moduledoc """
  The calls a minute of the open MCPs (#188 stage 7, ADR 0024): five counters in the core's
  `MishkaCmsCore.Runtime.States.RateLimitState` (Hammer on ETS), as the sign-in failures and a
  key's limit are, so a request reads nothing to be counted. Every HTTP request counts, a
  `tools/list` too. They are asked in this order, so an address over its own limit never uses up
  the MCP's:

  | Counter | Key | Limit | Who sets it |
  |---|---|---|---|
  | one address on one MCP | `hub:open:a:<mcp_id>:<address>` | the MCP's `calls_a_minute_each`, #{20} unless set | the MCP's form, under `each_most` |
  | one address on every open MCP of the node | `hub:open:ip:<address>` | `node_address`, #{60} | a master, All sites |
  | one MCP, every address | `hub:open:m:<mcp_id>` | the MCP's `calls_a_minute`, #{120} unless set | the MCP's form, under `mcp_most` |
  | every open MCP of one site | `hub:open:s:<site_id>` | `site`, #{600} | a master, per site |
  | every open MCP of the node | `hub:open:all` | `node`, #{3000} | a master, All sites |

  `address_room/1` is the door's first step for any request to `/mcp/<path>` that carries no
  `Authorization`, before anything is read, and the first step of any request to an open MCP:
  the second counter alone, so an address that asks for MCPs that do not exist, or for an MCP of
  a closed site, is slowed as one that calls them.

  A refused call counts two (`refused/2`): a `tools/call` the door did not run (a tool that is
  not there, arguments it refused) is one more hit on both address counters, so an address that
  probes for tools runs out of its minute twice as fast as one that calls them. These counters
  stay on `RateLimitState` rather than `ash_rate_limiter`, which limits one action per actor:
  they run at the door, before any Ash action, and count by address, MCP, site and node.
  `docs/agents/ash.md` says so. Signed-in callers have their own
  counters (`MishkaAutomation.Hub.Call.room/2`) and are never slowed by strangers.

  The address is `conn.remote_ip` as the host's `RemoteIp` plug read it (`x-forwarded-for` past
  the private addresses and `TRUSTED_PROXY_RANGES`), an IPv6 one by its /64
  (`MishkaAutomation.Hub.Auth.address/1`). It is never kept: not in the database, not in a log
  line. Only the `:slowed` event carries `address_hash/2`, an HMAC of it with a key that changes
  each day, cut to 8 bytes, so an operator's own log tool can group one abuser for one day.

  The limits are `ceilings/1`: a master's settings (scope `:master`), each its default unless
  set; a site's own values over All sites'.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :open, :slowed]` (`slowed_event/0`) when a counter refused
      a request, with the metadata `:site_id`, `:group`, `:counter` (`:address`, `:node_address`,
      `:mcp`, `:site`, `:node`) and `:address_hash`.
  """

  alias MishkaAutomation.Hub.{Auth, Group}
  alias MishkaCmsCore.Runtime.States.RateLimitState
  alias MishkaCmsCore.Settings

  @slowed [:mishka_cms, :automation_hub, :open, :slowed]
  @window :timer.minutes(1)
  @keys %{
    node_address: "automation.hub.open.node_address",
    node: "automation.hub.open.node",
    site: "automation.hub.open.site",
    each_most: "automation.hub.open.each_most",
    mcp_most: "automation.hub.open.mcp_most"
  }
  @shipped %{node_address: 60, node: 3000, site: 600, each_most: 120, mcp_most: 1200}
  @most %{node_address: 10_000, node: 100_000, site: 50_000, each_most: 1200, mcp_most: 12_000}
  @mcp %{each: 20, all: 120}

  @type counter :: :address | :node_address | :mcp | :site | :node

  @doc "The telemetry event of a request a counter refused, see the moduledoc."
  @spec slowed_event() :: [atom()]
  def slowed_event, do: @slowed

  @doc "The settings key of each ceiling a master keeps."
  @spec keys() :: %{atom() => String.t()}
  def keys, do: @keys

  @doc "What each ceiling ships with."
  @spec shipped() :: %{atom() => pos_integer()}
  def shipped, do: @shipped

  @doc "The highest value a master may give each ceiling."
  @spec most() :: %{atom() => pos_integer()}
  def most, do: @most

  @doc "What an open MCP's own two limits are unless its form sets them: `each` address and `all`."
  @spec mcp_defaults() :: %{each: pos_integer(), all: pos_integer()}
  def mcp_defaults, do: @mcp

  @doc """
  The ceilings of `site_id` (nil: All sites'), each the site's own, else All sites', else its
  default (`shipped/0`). The node limits are always All sites'. No query.
  """
  @spec ceilings(String.t() | nil) :: %{atom() => pos_integer()}
  def ceilings(site_id) do
    Map.new(@keys, fn {name, key} ->
      asked = if name in [:node_address, :node], do: nil, else: site_id
      {name, in_range(Settings.get(key, nil, asked), name)}
    end)
  end

  defp in_range(value, name) when is_integer(value) and value >= 1,
    do: min(value, Map.fetch!(@most, name))

  defp in_range(_unset, name), do: Map.fetch!(@shipped, name)

  @doc """
  The door's first step for a request with no `Authorization` (see the moduledoc): `:ok`, or
  `{:slow, :node_address, ms}` when the address passed its limit on every open MCP of the node.
  """
  @spec address_room(Plug.Conn.t()) :: :ok | {:slow, counter(), pos_integer()}
  def address_room(%Plug.Conn{} = conn) do
    address = Auth.address(conn)
    limit = ceilings(nil).node_address

    case RateLimitState.hit("hub:open:ip:" <> address, @window, limit) do
      {:allow, _count} -> :ok
      {:deny, ms} -> slowed(nil, nil, :node_address, address, ms)
    end
  end

  @doc """
  Counts one request of `conn` to the open MCP `group` of `site_id` (see the moduledoc):
  `:ok`, or `{:slow, counter, ms}` for the first counter over its limit, the later ones not
  counted. `counted_address?` is true when `address_room/1` already counted the address on the
  node.
  """
  @spec room(Plug.Conn.t(), Group.t(), String.t(), boolean()) ::
          :ok | {:slow, counter(), pos_integer()}
  def room(%Plug.Conn{} = conn, %Group{mcp_id: mcp_id} = group, site_id, counted_address?) do
    address = Auth.address(conn)
    ceilings = ceilings(site_id)
    {each, all} = limits(group, ceilings)

    counters = [
      {:address, "hub:open:a:#{mcp_id}:#{address}", each},
      {:node_address, "hub:open:ip:" <> address, ceilings.node_address},
      {:mcp, "hub:open:m:#{mcp_id}", all},
      {:site, "hub:open:s:#{site_id}", ceilings.site},
      {:node, "hub:open:all", ceilings.node}
    ]

    counters
    |> Enum.reject(fn {counter, _key, _limit} ->
      counted_address? and counter == :node_address
    end)
    |> Enum.reduce_while(:ok, fn {counter, key, limit}, :ok ->
      case RateLimitState.hit(key, @window, limit) do
        {:allow, _count} -> {:cont, :ok}
        {:deny, ms} -> {:halt, slowed(site_id, group.key, counter, address, ms)}
      end
    end)
  end

  @doc """
  One more hit for a call of `conn` to the open MCP `group` the door refused (see the moduledoc):
  on the address's counter of the MCP and on the node's, never on the MCP's, the site's or the
  node's own, so one prober never uses up the room of everyone else. Answers `:ok`; the next
  request is the one slowed.
  """
  @spec refused(Plug.Conn.t(), Group.t()) :: :ok
  def refused(%Plug.Conn{} = conn, %Group{mcp_id: mcp_id}) do
    address = Auth.address(conn)

    for key <- ["hub:open:a:#{mcp_id}:#{address}", "hub:open:ip:" <> address],
        do: RateLimitState.inc(key, @window)

    :ok
  end

  @doc """
  The two limits of the open MCP `group` under `ceilings`: one address's and every address's,
  each the MCP's own, else `mcp_defaults/0`, never past the master's ceiling.
  """
  @spec limits(Group.t(), map()) :: {pos_integer(), pos_integer()}
  def limits(%Group{} = group, ceilings) do
    each = min(group.calls_a_minute_each || @mcp.each, ceilings.each_most)
    all = min(group.calls_a_minute || @mcp.all, ceilings.mcp_most)
    {each, all}
  end

  @doc """
  How many requests the open MCP `mcp_id` had in this minute, of every address: the live
  counter. No query.
  """
  @spec this_minute(String.t()) :: non_neg_integer()
  def this_minute(mcp_id) when is_binary(mcp_id),
    do: RateLimitState.get("hub:open:m:#{mcp_id}", @window)

  defp slowed(site_id, group, counter, address, ms) do
    :telemetry.execute(@slowed, %{count: 1}, %{
      site_id: site_id,
      group: group,
      counter: counter,
      address_hash: address_hash(address)
    })

    {:slow, counter, max(ms, 1)}
  end

  @doc """
  The address `address` as the `:slowed` event names it: an HMAC with a key of the day `date`,
  cut to 8 bytes, in hex. The same address gives the same word all day and another one the next.
  """
  @spec address_hash(String.t(), Date.t()) :: String.t()
  def address_hash(address, date \\ Date.utc_today()) when is_binary(address) do
    day = :crypto.mac(:hmac, :sha256, secret(), Date.to_iso8601(date))

    :hmac
    |> :crypto.mac(:sha256, day, address)
    |> binary_part(0, 8)
    |> Base.encode16(case: :lower)
  end

  defp secret do
    with endpoint when is_atom(endpoint) and not is_nil(endpoint) <-
           Application.get_env(:mishka_cms_core, :endpoint),
         true <- function_exported?(endpoint, :config, 1),
         base when is_binary(base) <- endpoint.config(:secret_key_base) do
      base
    else
      _none -> node_secret()
    end
  end

  defp node_secret do
    case :persistent_term.get({__MODULE__, :secret}, nil) do
      nil ->
        secret = :crypto.strong_rand_bytes(32)
        :persistent_term.put({__MODULE__, :secret}, secret)
        secret

      secret ->
        secret
    end
  end
end
