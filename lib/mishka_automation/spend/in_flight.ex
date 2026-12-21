# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.InFlight do
  @moduledoc """
  The worst cases of the calls still in flight against each budget, on this node (#258), so calls
  sent at once near a cap cannot pass it together: a call's cost reaches the day lines only once
  it answered, so without this every call started before the first one answered would see the
  same spend.

    * `reserve/3` holds a call's worst case against each of its budgets and answers what the
      calls held before it hold against each: the gate adds it to what the budget spent. Each
      budget's sum is one atomic `:ets.update_counter/4`, so of many calls at once each sees
      every call that held before it, and exactly as many go as fit. A process makes one call at
      a time: its second `reserve/3` lets its first go. It sweeps first (`sweep/0`), so a hold
      whose call ended without a release never counts.
    * `release/0` lets the calling process's hold go: `MishkaAutomation.AI.Call` calls it when
      its call ends, whatever it answered (an answer, a refusal, an error, a snooze, a timeout,
      a stop), and the gate's `Release` once the call's usage row is kept
      (`"automation:spend:recorded"`).
    * `sweep/0` lets go the holds of processes that exited (a killed caller) and of calls past
      their longest wait (`until`, a call that never came back).
    * `others/1` is what the other calls hold now, without holding anything; it sweeps first
      too.
    * `once?/2` is true the first time a moment (a budget held or near in one period) is asked
      about on this node, for telling people once.

  The sums are kept in billionths of a dollar. They live in this node's memory: no query and no
  process a call waits on. A sweep reads the holds alone (one `:ets.select/2` over their keys) and
  asks each holder `Process.alive?/1`, so it costs one look a call in flight. The table belongs to
  a small process started on the first hold under `MishkaAutomation.Engine.Instances`
  (`MishkaAutomation.Helpers.NodeTable`). Each node holds its own calls, so a cluster of `n` nodes
  may pass a cap by what its other nodes hold in flight.
  """

  use GenServer

  alias MishkaAutomation.Helpers.NodeTable

  @table __MODULE__
  @nano Decimal.new(1_000_000_000)

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc false
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @impl GenServer
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :ordered_set, write_concurrency: true])
    {:ok, nil}
  end

  @doc """
  Holds `worst` (dollars) of the calling process against each budget id of `budget_ids` for at
  most `until_ms` milliseconds, and answers what the calls held before it hold against each:
  `%{budget_id => dollars}`. A `worst` of zero holds nothing.
  """
  @spec reserve([String.t()], Decimal.t(), non_neg_integer()) :: %{String.t() => Decimal.t()}
  def reserve(budget_ids, %Decimal{} = worst, until_ms) do
    ensure()
    release()
    sweep()
    held(budget_ids, nano(worst), System.monotonic_time(:millisecond) + until_ms)
  end

  defp held(budget_ids, 0, _until), do: others(budget_ids)

  defp held(budget_ids, nano, until) do
    :ets.insert(@table, {{:hold, self()}, Enum.map(budget_ids, &{&1, nano}), until})

    Map.new(budget_ids, fn id ->
      {id, dollars(:ets.update_counter(@table, {:sum, id}, nano, {{:sum, id}, 0}) - nano)}
    end)
  end

  @doc "What the calls other than the calling process's hold against each of `budget_ids`."
  @spec others([String.t()]) :: %{String.t() => Decimal.t()}
  def others(budget_ids) do
    ensure()
    sweep()
    mine = mine()

    Map.new(budget_ids, fn id ->
      {id, dollars(sum(id) - Map.get(mine, id, 0))}
    end)
  end

  defp sum(id) do
    case :ets.lookup(@table, {:sum, id}) do
      [{_key, nano}] -> nano
      [] -> 0
    end
  end

  defp mine do
    case :ets.lookup(@table, {:hold, self()}) do
      [{_key, entries, _until}] -> Map.new(entries)
      [] -> %{}
    end
  end

  @doc "Lets the calling process's hold go, if it holds one."
  @spec release() :: :ok
  def release, do: let_go(self())

  @doc """
  Lets go every hold whose process exited or whose call is past its longest wait; answers how
  many.
  """
  @spec sweep() :: non_neg_integer()
  def sweep do
    ensure()
    now = System.monotonic_time(:millisecond)

    @table
    |> :ets.select([{{{:hold, :"$1"}, :_, :"$2"}, [], [{{:"$1", :"$2"}}]}])
    |> Enum.filter(fn {pid, until} -> until <= now or not Process.alive?(pid) end)
    |> Enum.count(fn {pid, _until} -> let_go(pid) == :ok end)
  end

  defp let_go(pid) do
    case :ets.whereis(@table) != :undefined and :ets.take(@table, {:hold, pid}) do
      [{_key, entries, _until}] ->
        Enum.each(entries, fn {id, nano} ->
          :ets.update_counter(@table, {:sum, id}, {2, -nano, 0, 0}, {{:sum, id}, 0})
        end)

        :ok

      _none ->
        :none
    end
  end

  @doc """
  True the first time `moment` (any term, such as `{:held, budget_id}`) is asked about for
  `period` (a date, the first day of the budget's period) on this node; the moment's earlier
  periods are forgotten then.
  """
  @spec once?(term(), Date.t()) :: boolean()
  def once?(moment, %Date{} = period) do
    ensure()
    key = Date.to_iso8601(period)

    case :ets.insert_new(@table, {{:told, moment, key}, true}) do
      true ->
        :ets.select_delete(@table, [{{{:told, moment, :"$1"}, :_}, [{:<, :"$1", key}], [true]}])
        true

      false ->
        false
    end
  end

  defp nano(worst),
    do: worst |> Decimal.mult(@nano) |> Decimal.round(0, :ceiling) |> Decimal.to_integer()

  defp dollars(nano), do: nano |> max(0) |> Decimal.new() |> Decimal.div(@nano)

  defp ensure, do: NodeTable.ensure(@table, __MODULE__)
end
