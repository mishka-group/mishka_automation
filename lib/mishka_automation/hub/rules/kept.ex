# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.Kept do
  @moduledoc """
  The hub's rules a person keeps for every site (a master on All sites: the master lock), for
  one site, for one MCP the site made and for one key or sign-in (#193, ADR 0023): the rows of
  `MishkaAutomation.HubRule`, kept in memory a scope at a time, so the door reads no table on a
  call.

  A scope is `nil` (All sites), a site's id, `{:mcp, mcp_id}` or `{:key, client_id}`
  (`t:scope/0`). The door reads an MCP's rules with `of_row/1` when it builds the MCP's group
  (`MishkaAutomation.Hooks.HubMadeGroups`) and a key's when it signs the key in
  (`MishkaAutomation.Hub.Auth`), so a request reads no more than it did when they were columns
  of those rows.

  All sites' list and the site's list are **added together**, never merged key by key, so a site
  cannot replace or take away a master's rule: All sites' rules come with the source `:master`,
  the site's with `:site`.

  ## Never allowed

  `never/1` keeps one more list a site: the patterns of its "Never allowed, at any level"
  (`MishkaAutomation.BlockRule`), which no workflow of the site may run. The door
  (`MishkaAutomation.Hub.Rules`) and the engine (`MishkaAutomation.Engine.Walk`) ask it at the
  moment of a call or a step, so it lives in the same memory under the scope `{:never, site_id}`:
  one read a site the first time, none after it, and a rule added or lifted holds from the next
  call on (`MishkaAutomation.Resources.Changes.BlockRuleChanged`). It is read again after
  30 seconds whatever was told, so a node that missed the message is behind no longer than that.
  A read that fails keeps nothing and answers the error, so its caller refuses.

  ## Memory

  This process owns one ETS table on its node and does nothing else: a read runs in the caller.
  The first read on a node reads every scope's rules at once, in one query; a scope with no rule then costs nothing. A change of a scope's rules (after
  its transaction, `forget/1`) marks that scope stale under a new generation on this node at
  once and tells every other node on `"automation:hub_rules:kept"`, whose process does the same;
  the next read of that scope reads it alone again. A read that began before a change keeps
  nothing, so a stale list is never kept. With the table missing (the process not started)
  every read goes to the database.

  A rule is added, changed or taken away only through `MishkaAutomation.ToolChange :rule`
  (`MishkaAutomation.Hub.Rules.add/3`, `change/4` and `remove/4`), so a rule and its line of the
  activity log are kept together.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :rules, :kept_read]` (`read_event/0`) when a scope is read
      from the database, with the metadata `:site_id` (the scope; `:all` for the first read of
      every scope).
  """

  use GenServer

  alias MishkaAutomation.{BlockRule, HubRule}
  alias MishkaAutomation.Hub.{Rule, Rules}

  @table __MODULE__
  @topic "automation:hub_rules:kept"
  @read [:mishka_cms, :automation_hub, :rules, :kept_read]
  @never_ms 30_000

  @typedoc "Where kept rules hold: All sites (nil), a site, one MCP or one key; or a site's Never allowed."
  @type scope ::
          String.t() | nil | {:mcp, String.t()} | {:key, String.t()} | {:never, String.t()}

  @typedoc "One rule of a site's Never allowed (`MishkaAutomation.BlockRule`)."
  @type never :: %{pattern: String.t(), why: String.t()}

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, @topic)
    {:ok, %{}}
  end

  @impl true
  def handle_info({:hub_rules_kept, scope}, state) do
    bump(scope)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc "The telemetry event of a scope read from the database, see the moduledoc."
  @spec read_event() :: [atom()]
  def read_event, do: @read

  @doc """
  The rules kept for `site_id`: All sites' (source `:master`), then the site's own (source
  `:site`); for All sites (nil) only All sites'. A kept rule that no longer builds is left out.
  """
  @spec of(String.t() | nil) :: [Rule.t()]
  def of(nil), do: own(nil, :master)
  def of(site_id), do: own(nil, :master) ++ own(site_id, :site)

  @doc """
  The rules kept on one MCP (`{:mcp, mcp_id}`, source `:mcp`) or one key or sign-in
  (`{:key, client_id}`, source `:key`). No query once the memory holds them.
  """
  @spec of_row({:mcp | :key, String.t()}) :: [Rule.t()]
  def of_row({kind, id} = scope) when kind in [:mcp, :key] and is_binary(id), do: own(scope, kind)

  @doc "The rules `scope` itself keeps (All sites' own for nil), with the source they are read as."
  @spec own(scope(), :master | :site | :mcp | :key) :: [Rule.t()]
  def own(scope, source) do
    scope
    |> rows()
    |> Enum.flat_map(fn {id, map} ->
      case Rules.built(Map.put(map, "id", id), source) do
        {:ok, rule} -> [rule]
        {:error, _reason} -> []
      end
    end)
  end

  @doc """
  The site's "Never allowed" (`MishkaAutomation.BlockRule`), the oldest first: `{:ok, rules}`, or
  `{:error, error}` when they could not be read, which its caller takes as a refusal. No query once
  the memory holds them.
  """
  @spec never(String.t()) :: {:ok, [never()]} | {:error, term()}
  def never(site_id) when is_binary(site_id) do
    scope = {:never, site_id}
    generation = generation(scope)
    now = System.monotonic_time(:millisecond)

    case :ets.whereis(@table) != :undefined and :ets.lookup(@table, {:rows, scope}) do
      [{_key, ^generation, {rows, until}}] when until > now -> {:ok, rows}
      _not_kept -> read_never(site_id, generation)
    end
  end

  defp read_never(site_id, generation) do
    scope = {:never, site_id}
    :telemetry.execute(@read, %{count: 1}, %{site_id: scope})

    with {:ok, rules} <-
           BlockRule
           |> Ash.Query.for_read(:list, %{}, tenant: site_id, authorize?: false)
           |> Ash.Query.select([:pattern, :why])
           |> Ash.read() do
      rows = Enum.map(rules, &Map.take(&1, [:pattern, :why]))
      until = System.monotonic_time(:millisecond) + @never_ms
      :ok = keep(scope, generation, {rows, until})
      {:ok, rows}
    end
  end

  # A rule that changed while the list was read moved the generation on: that list is not kept.
  defp keep(scope, generation, rows) do
    if :ets.whereis(@table) != :undefined and generation(scope) == generation,
      do: :ets.insert(@table, {{:rows, scope}, generation, rows})

    :ok
  end

  @doc "The kept rule `id` of `scope`'s own list (All sites' for nil) as a rule of `source`, or `:error`."
  @spec find(scope(), String.t(), :master | :site | :mcp | :key) :: {:ok, Rule.t()} | :error
  def find(scope, id, source) do
    with {^id, map} <- scope |> rows() |> List.keyfind(id, 0),
         {:ok, rule} <- Rules.built(Map.put(map, "id", id), source) do
      {:ok, rule}
    else
      _none -> :error
    end
  end

  @doc """
  Forgets the kept rules of `scope` (nil: All sites') on every node, so the next read takes
  them from the database: called once a change of them is committed.
  """
  @spec forget(scope()) :: :ok
  def forget(scope) do
    bump(scope)

    # This node's own process is left out: it would clear the scope again after a read that
    # already took the change.
    Phoenix.PubSub.broadcast_from(
      MishkaCmsCore.PubSub,
      GenServer.whereis(__MODULE__) || self(),
      @topic,
      {:hub_rules_kept, scope}
    )
  end

  @doc """
  Forgets the kept rules of `scope` on this node alone: for a job that acts on a change another node
  may have made a moment ago, before its message came.
  """
  @spec stale(scope()) :: :ok
  def stale(scope), do: bump(scope)

  defp rows(scope) do
    case :ets.whereis(@table) do
      :undefined -> read(scope)
      _table -> kept(scope)
    end
  end

  # A scope changed since it was read is kept as `:stale` under its new generation; a scope with
  # no entry has not changed since every scope was read at once, so it keeps no rule.
  defp kept(scope) do
    generation = generation(scope)

    case :ets.lookup(@table, {:rows, scope}) do
      [{_key, ^generation, rows}] when is_list(rows) -> rows
      [{_key, _old_or_stale, _rows}] -> reread(scope, generation)
      [] -> unread(scope)
    end
  end

  defp reread(scope, generation) do
    rows = read(scope)

    :ok = keep(scope, generation, rows)
    rows
  end

  defp unread(scope) do
    case :ets.lookup(@table, :complete) do
      [{:complete, true}] -> []
      [] -> scope |> read_all() |> Map.get(scope, [])
    end
  end

  # Every scope at once, in one read, the first time any scope is read on this node.
  defp read_all(_scope) do
    epoch = generation(:epoch)
    :telemetry.execute(@read, %{count: 1}, %{site_id: :all})

    scopes =
      HubRule
      |> Ash.Query.for_read(:every_kept, %{}, authorize?: false)
      |> Ash.read!()
      |> Enum.group_by(&scope_of/1, &{&1.id, &1.rule})

    if generation(:epoch) == epoch do
      :ets.insert(
        @table,
        for({scope, rows} <- scopes, do: {{:rows, scope}, generation(scope), rows})
      )

      :ets.insert(@table, {:complete, true})
    end

    scopes
  end

  defp read(scope) do
    :telemetry.execute(@read, %{count: 1}, %{site_id: scope})

    HubRule
    |> Ash.Query.for_read(:kept, arguments(scope), authorize?: false)
    |> Ash.read!()
    |> Enum.map(&{&1.id, &1.rule})
  end

  defp arguments({:mcp, mcp_id}), do: %{mcp_id: mcp_id}
  defp arguments({:key, client_id}), do: %{client_id: client_id}
  defp arguments(site_id), do: %{site_id: site_id}

  defp scope_of(%HubRule{mcp_id: mcp_id}) when is_binary(mcp_id), do: {:mcp, mcp_id}
  defp scope_of(%HubRule{client_id: client_id}) when is_binary(client_id), do: {:key, client_id}
  defp scope_of(%HubRule{site_id: site_id}), do: site_id

  defp generation(key) do
    case :ets.whereis(@table) != :undefined and :ets.lookup(@table, {:generation, key}) do
      [{_key, generation}] -> generation
      _none -> 0
    end
  end

  defp bump(scope) do
    if :ets.whereis(@table) != :undefined do
      :ets.update_counter(@table, {:generation, :epoch}, 1, {{:generation, :epoch}, 0})

      generation =
        :ets.update_counter(@table, {:generation, scope}, 1, {{:generation, scope}, 0})

      :ets.insert(@table, {{:rows, scope}, generation, :stale})
    end

    :ok
  end
end
