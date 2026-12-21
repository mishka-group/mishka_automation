# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Limits do
  @moduledoc """
  A model provider's requests and tokens a minute (`MishkaAutomation.ModelProvider.limits/1`,
  `rpm` and `tpm`), counted for each provider row and site, so one site's calls never use
  another's minute.

    * `take/3` counts one request before a call: `:ok`, or `{:snooze, seconds}` until the next
      minute when this minute already has `rpm` requests or `tpm` tokens.
    * `spent/3` adds the tokens a call used once it answered.

  The counts live in this node's memory (one `:ets.update_counter/4` a call, no query), as
  `MishkaAutomation.Memory.Connections` counts a connection's calls a minute; each node keeps its
  own, so a cluster of `n` nodes may reach `n` times the limit. A minute's counts are dropped
  when the next minute's first call is counted. The table belongs to a small process started on
  the first call under `MishkaAutomation.Engine.Instances`; it holds no state and no call waits
  on it.
  """

  use GenServer

  @table __MODULE__

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc false
  def child_spec(opts), do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}

  @impl GenServer
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    {:ok, nil}
  end

  @doc """
  Counts one request of `provider` (a row with `id` and `limits`) on `site_id`: `:ok`, or
  `{:snooze, seconds}` until the next minute when it is over its requests or tokens a minute.
  """
  @spec take(String.t(), map()) :: :ok | {:snooze, pos_integer()}
  def take(site_id, %{id: id} = provider) do
    ensure()
    %{"rpm" => rpm, "tpm" => tpm} = MishkaAutomation.ModelProvider.limits(provider)
    {minute, left} = now()
    forget(site_id, id, minute)

    requests = :ets.update_counter(@table, {site_id, id, :requests, minute}, 1, {nil, 0})
    tokens = tokens(site_id, id, minute)

    case requests <= rpm and tokens < tpm do
      true -> :ok
      false -> {:snooze, left}
    end
  end

  @doc "Adds the `tokens` a call of `provider` on `site_id` used to this minute's count."
  @spec spent(String.t(), map(), non_neg_integer()) :: :ok
  def spent(_site_id, _provider, 0), do: :ok

  def spent(site_id, %{id: id}, tokens) when is_integer(tokens) and tokens > 0 do
    ensure()
    {minute, _left} = now()
    :ets.update_counter(@table, {site_id, id, :tokens, minute}, tokens, {nil, 0})
    :ok
  end

  defp tokens(site_id, id, minute) do
    case :ets.lookup(@table, {site_id, id, :tokens, minute}) do
      [{_key, tokens}] -> tokens
      [] -> 0
    end
  end

  # Every count of `site_id`'s provider `id` older than `minute`, however long ago its last call.
  defp forget(site_id, id, minute) do
    :ets.select_delete(@table, [{{{site_id, id, :_, :"$1"}, :_}, [{:<, :"$1", minute}], [true]}])
  end

  defp now do
    second = System.system_time(:second)
    {div(second, 60), 60 - rem(second, 60)}
  end

  defp ensure do
    case :ets.whereis(@table) do
      :undefined ->
        started(DynamicSupervisor.start_child(MishkaAutomation.Engine.Instances, __MODULE__))

      _table ->
        :ok
    end
  end

  defp started({:ok, _pid}), do: :ok
  # The name is taken before `init/1` made the table: waiting on the process's state waits for it.
  defp started({:error, {:already_started, pid}}) do
    _waited = :sys.get_state(pid)
    :ok
  end
end
