# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Connections do
  @moduledoc """
  A site's connections opened for memory runs (#142, ADR 0017, decided by the owner on
  2026-12-11), so an HTTP step of a memory run signs in through a connection and reads no row.

  `signed/3` answers what `MishkaAutomation.sign_connection/4` answers a durable run: the address
  and the function that signs the request. The first call of a connection on a node opens it
  (`MishkaAutomation.Resources.Actions.Sign.for_memory/2`, one read) and keeps it in this node's
  memory, its secret only inside the signing function: never written to a row, a file, a line or
  telemetry, and never in a run's answer or its failure. A refusal (missing, paused, ended, of
  another host) is not kept.

  A connection changed or deleted (`MishkaAutomation.Resources.Notifiers.MemoryNotices`) is
  forgotten on every node at once: the site's opened connections are dropped (`forget/1`, which
  tells the others on `"automation:memory"`, heard by `MishkaAutomation.Memory.Keeper`), so the
  next call opens it again from its row. One whose `ends_at` has passed is refused at its use.

  A memory call through a connection writes nothing about it: it does not set its last use, mark
  it refused on a `401` or keep the call among its calls (`MishkaAutomation.ConnectionCall`), as a
  durable run's does.

  The table is the Keeper's (`tables/0`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.Sign

  @table __MODULE__
  @topic "automation:memory"
  @pubsub MishkaCmsCore.PubSub

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ok
  end

  @doc """
  The request of a memory run to `url` through the connection `name` of `site_id`, signed:
  `{:ok, %{url:, attach:, connection:}}`, or `{:error, sentence}`.
  """
  @spec signed(String.t(), String.t(), String.t() | nil) :: {:ok, map()} | {:error, String.t()}
  def signed(site_id, name, url) do
    with {:ok, %{connection: connection} = opened} <- opened(site_id, name),
         :ok <- not_ended(connection),
         {:ok, address} <- Sign.address_of(connection, url) do
      {:ok, %{url: address, attach: opened.attach, connection: connection}}
    else
      {:error, _why, sentence} -> {:error, sentence}
    end
  end

  defp opened(site_id, name) do
    case :ets.lookup(@table, {site_id, name}) do
      [{_key, opened}] -> {:ok, opened}
      [] -> site_id |> Sign.for_memory(name) |> kept({site_id, name})
    end
  end

  defp kept({:ok, opened}, key) do
    :ets.insert(@table, {key, opened})
    {:ok, opened}
  end

  defp kept(refused, _key), do: refused

  defp not_ended(%{ends_at: %DateTime{} = ends_at} = connection) do
    case DateTime.compare(ends_at, DateTime.utc_now()) do
      :gt ->
        :ok

      _passed ->
        {:error, :ended,
         gettext(~s(The connection "%{name}" has ended.), name: to_string(connection.name))}
    end
  end

  defp not_ended(_connection), do: :ok

  @doc """
  Forgets the connections of `site_id` opened on this node, and tells every other node to (the
  change's own process calls it, so its next call reads the change).
  """
  @spec forget(String.t()) :: :ok | {:error, term()}
  def forget(site_id) do
    drop(site_id)
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_memory, :connections, site_id})
  end

  @doc "Forgets the connections of `site_id` opened on this node."
  @spec drop(String.t()) :: true
  def drop(site_id), do: :ets.match_delete(@table, {{site_id, :_}, :_})

  @doc "Whether a connection `name` of `site_id` is open on this node."
  @spec open?(String.t(), String.t()) :: boolean()
  def open?(site_id, name), do: :ets.member(@table, {site_id, name})
end
