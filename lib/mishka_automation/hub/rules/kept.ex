# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.Kept do
  @moduledoc """
  The hub's rules a person keeps for every site (a master on All sites: the master lock) and for
  one site (#193, ADR 0023): the rows of `MishkaAutomation.HubRule`, kept in memory a scope at a
  time, so the door reads no table on a call.

  All sites' list and the site's list are **added together**, never merged key by key, so a site
  cannot replace or take away a master's rule: All sites' rules come with the source `:master`,
  the site's with `:site`.

  ## Memory

  This process owns one ETS table on its node and does nothing else: a read runs in the caller.
  The first read on a node reads every scope's rules at once (`nil` for All sites, or a site's
  id), in one query; a scope with no rule then costs nothing. A change of a scope's rules (after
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
      from the database, with the metadata `:site_id` (`:all` for the first read of every scope).
  """

  use GenServer

  alias MishkaAutomation.Hub.{Rule, Rules}
  alias MishkaAutomation.HubRule

  @table __MODULE__
  @topic "automation:hub_rules:kept"
  @read [:mishka_cms, :automation_hub, :rules, :kept_read]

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

  @doc "The rules `site_id` itself keeps (All sites' own for nil), with the source they are read as."
  @spec own(String.t() | nil, :master | :site) :: [Rule.t()]
  def own(site_id, source) do
    site_id
    |> rows()
    |> Enum.flat_map(fn {id, map} ->
      case Rules.built(Map.put(map, "id", id), source) do
        {:ok, rule} -> [rule]
        {:error, _reason} -> []
      end
    end)
  end

  @doc "The kept rule `id` of `site_id`'s own list (All sites' for nil) as a rule of `source`, or `:error`."
  @spec find(String.t() | nil, String.t(), :master | :site) :: {:ok, Rule.t()} | :error
  def find(site_id, id, source) do
    with {^id, map} <- site_id |> rows() |> List.keyfind(id, 0),
         {:ok, rule} <- Rules.built(Map.put(map, "id", id), source) do
      {:ok, rule}
    else
      _none -> :error
    end
  end

  @doc """
  Forgets the kept rules of `site_id` (nil: All sites') on every node, so the next read takes
  them from the database: called once a change of them is committed.
  """
  @spec forget(String.t() | nil) :: :ok
  def forget(site_id) do
    bump(site_id)

    Phoenix.PubSub.broadcast_from(
      MishkaCmsCore.PubSub,
      self(),
      @topic,
      {:hub_rules_kept, site_id}
    )
  end

  defp rows(site_id) do
    case :ets.whereis(@table) do
      :undefined -> read(site_id)
      _table -> kept(site_id)
    end
  end

  # A scope changed since it was read is kept as `:stale` under its new generation; a scope with
  # no entry has not changed since every scope was read at once, so it keeps no rule.
  defp kept(site_id) do
    generation = generation(site_id)

    case :ets.lookup(@table, {:rows, site_id}) do
      [{_key, ^generation, rows}] when is_list(rows) -> rows
      [{_key, _old_or_stale, _rows}] -> reread(site_id, generation)
      [] -> unread(site_id)
    end
  end

  defp reread(site_id, generation) do
    rows = read(site_id)

    if generation(site_id) == generation,
      do: :ets.insert(@table, {{:rows, site_id}, generation, rows})

    rows
  end

  defp unread(site_id) do
    case :ets.lookup(@table, :complete) do
      [{:complete, true}] -> []
      [] -> site_id |> read_all() |> Map.get(site_id, [])
    end
  end

  # Every scope at once, in one read, the first time any scope is read on this node.
  defp read_all(_site_id) do
    epoch = generation(:epoch)
    :telemetry.execute(@read, %{count: 1}, %{site_id: :all})

    scopes =
      HubRule
      |> Ash.Query.for_read(:every_kept, %{}, authorize?: false)
      |> Ash.read!()
      |> Enum.group_by(& &1.site_id, &{&1.id, &1.rule})

    if generation(:epoch) == epoch do
      :ets.insert(
        @table,
        for({scope, rows} <- scopes, do: {{:rows, scope}, generation(scope), rows})
      )

      :ets.insert(@table, {:complete, true})
    end

    scopes
  end

  defp read(site_id) do
    :telemetry.execute(@read, %{count: 1}, %{site_id: site_id})

    HubRule
    |> Ash.Query.for_read(:kept, %{site_id: site_id}, authorize?: false)
    |> Ash.read!()
    |> Enum.map(&{&1.id, &1.rule})
  end

  defp generation(key) do
    case :ets.lookup(@table, {:generation, key}) do
      [{_key, generation}] -> generation
      [] -> 0
    end
  end

  defp bump(site_id) do
    if :ets.whereis(@table) != :undefined do
      :ets.update_counter(@table, {:generation, :epoch}, 1, {{:generation, :epoch}, 0})

      generation =
        :ets.update_counter(@table, {:generation, site_id}, 1, {{:generation, site_id}, 0})

      :ets.insert(@table, {{:rows, site_id}, generation, :stale})
    end

    :ok
  end
end
