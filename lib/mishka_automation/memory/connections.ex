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

  "Who may use it" holds as for a durable run (`MishkaAutomation.Resources.Actions.Sign.allowed/3`):
  the workflow's project and owner are read once and kept beside its connections, and a run that
  started by itself uses a connection only when "Runs that start by themselves" is on. "Calls a
  minute, at most" counts the memory calls of the minute, of every node together
  (`MishkaAutomation.Memory.Admission.place/3`); a durable run counts the rows of its calls, so the
  limit holds for each apart.

  A connection changed or deleted (`MishkaAutomation.Resources.Notifiers.MemoryNotices`), or a
  workflow moved to another project or owner, is forgotten on every node at once: the site's
  opened connections are dropped (`forget/1`, which tells the others on `"automation:memory"`,
  heard by `MishkaAutomation.Memory.Keeper`), so the next call opens it again from its row. One
  whose `ends_at` has passed is refused at its use.

  A call is written down as a durable one is, but never in the run (`used/4`): its last use and
  whether the other side refused it (`401`, `403`) wait in a table, and the Keeper's minute tick
  writes one `:used` update a connection (`flush/0`, which reads the row it updates), with the
  time of its last call. Its calls
  (`MishkaAutomation.ConnectionCall`) are sampled as runs are: one in the run's `sample_every`,
  and each refused or failed call up to 20 a connection a minute, written in one bulk create a
  site by the same tick, with no run (a memory run has no row to point to).

  A refusal (by the other side, or by "Who may use it") counts toward the workflow skipping its
  runs, and an answer after one makes the connection work again, as for a durable run
  (`MishkaAutomation.Connection.Skips`, ADR 0020): rows are read and written only on a refusal
  and on the first answer after one that took the secret.

  A model call (`MishkaAutomation.AI.Call`, and Knowledge's embeds, reranks and recordings) notes the use of
  its key in the same table (`noted/2`), so "Last used" of a key is at most a minute late and no
  call writes a row for it.

  The tables are the Keeper's (`tables/0`).

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :refused]` as a durable run's refusal, with `run_id`
      the memory run's key.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Connection
  alias MishkaAutomation.Connection.{Calls, Skips}
  alias MishkaAutomation.Memory.Admission
  alias MishkaAutomation.Resources.Actions.Sign

  @table __MODULE__
  @uses MishkaAutomation.Memory.Connections.Uses
  @refused [:mishka_cms, :automation_connection, :refused]
  @failed_calls 20
  @topic "automation:memory"
  @pubsub MishkaCmsCore.PubSub

  @doc false
  @spec tables() :: :ok
  def tables do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@uses, [:named_table, :public, :set, write_concurrency: true])
    :ok
  end

  @doc """
  The request of a memory run to `url` through the connection `name` of `site_id`, signed:
  `{:ok, %{url:, attach:, connection:}}`, or `{:error, why, sentence}` as
  `MishkaAutomation.sign_connection/4` refuses. `run` holds the run's `:workflow_id`,
  `:started_by_kind` and `:run_id` (its key).
  """
  @spec signed(String.t(), String.t(), String.t() | nil, map()) ::
          {:ok, map()} | {:error, atom(), String.t()}
  def signed(site_id, name, url, run) do
    with {:ok, %{connection: connection} = opened} <- opened(site_id, name),
         :ok <- not_ended(connection),
         :ok <-
           connection
           |> Sign.allowed(run[:started_by_kind], workflow(site_id, run))
           |> counted(connection, run),
         :ok <- in_limit(connection),
         {:ok, address} <- Sign.address_of(connection, url) do
      {:ok, %{url: address, attach: opened.attach, connection: connection}}
    else
      {:error, why, _sentence} = refused ->
        meta = %{site_id: site_id, run_id: run[:run_id], connection: name, why: why}
        :telemetry.execute(@refused, %{}, meta)
        refused
    end
  end

  # A refusal of "Who may use it" counts toward the workflow skipping its runs (ADR 0020).
  defp counted({:error, why, _sentence} = refused, connection, run)
       when why in [:not_here, :unattended] do
    Skips.refused(connection, %{workflow_id: run[:workflow_id], run: key(run[:run_id])})
    refused
  end

  defp counted(allowed, _connection, _run), do: allowed

  defp workflow(site_id, %{workflow_id: id}) do
    fn ->
      case :ets.lookup(@table, {site_id, {:workflow, id}}) do
        [{_key, workflow}] ->
          workflow

        [] ->
          workflow = Sign.workflow_of(site_id, id)
          :ets.insert(@table, {{site_id, {:workflow, id}}, workflow})
          workflow
      end
    end
  end

  defp in_limit(%{calls_per_minute: nil}), do: :ok

  defp in_limit(%{id: id, site_id: site_id, calls_per_minute: most} = connection) do
    case Admission.place({:calls, id, minute()}, most, site_id) do
      {:ok, _place} -> :ok
      :full -> Sign.busy(connection)
    end
  end

  defp minute, do: div(System.system_time(:second), 60)

  @doc """
  Writes down a call a memory run made through `connection`, for the Keeper's minute tick
  (`flush/0`): `response` and `answer` as `MishkaAutomation.Connection.Calls.record/4` takes them,
  `call` its `:workflow_id`, `:step_id`, `:method`, `:url`, `:ms` and `:sample_every`. Two table
  writes, no row.
  """
  @spec used(map(), {:ok, map()} | {:refused | :error, term()}, term(), map()) :: :ok
  def used(connection, response, answer, call) do
    refused? = response |> status() |> Skips.refused?()
    at = DateTime.utc_now()
    use_at(connection, at, refused?)
    row = Calls.row(connection, response, answer, Map.put(call, :run_id, nil))
    if kept?(connection.id, row.outcome, call[:sample_every]), do: keep(connection, row, at)

    skips(
      connection,
      %{workflow_id: call[:workflow_id], run: key(call[:run_key])},
      refused?
    )

    :ok
  end

  @doc """
  Notes that a call just went out signed with `connection`, and whether the other side refused its
  key (nil when it did not say, which keeps what is known), for the Keeper's minute tick
  (`flush/0`): one table write, no row and no query. While the
  Keeper starts again there is no table, and the use is not noted.
  """
  @spec noted(map(), boolean() | nil) :: :ok
  def noted(connection, refused?) when is_boolean(refused?) or is_nil(refused?) do
    if :ets.whereis(@uses) != :undefined, do: use_at(connection, DateTime.utc_now(), refused?)
    :ok
  end

  defp status({:ok, %{status: status}}), do: status
  defp status(_no_answer), do: nil

  # An answer that says nothing about the secret keeps what the minute's calls before it said.
  defp use_at(connection, at, nil) do
    key = {:used, connection.site_id, connection.id}
    :ets.update_element(@uses, key, {2, at}, {key, at, nil})
  end

  defp use_at(connection, at, refused?),
    do: :ets.insert(@uses, {{:used, connection.site_id, connection.id}, at, refused?})

  # A refusal counts toward the workflow skipping its runs, and an answer after one makes the
  # connection work again (ADR 0020). This node's opened connection follows at once, so only the
  # first call after a change reads or writes a row; the others read the flag it keeps.
  defp skips(_connection, _run, nil), do: :ok

  defp skips(connection, run, true) do
    Skips.refused(connection, run)
    mark(connection, %{refused_at: DateTime.utc_now()})
  end

  defp skips(%{refused_at: nil, skipping_since: nil}, _run, false), do: :ok

  defp skips(connection, _run, false) do
    Skips.cleared(connection)
    mark(connection, %{refused_at: nil, skipping_since: nil})
  end

  defp key(nil), do: nil
  defp key(key), do: key |> to_string() |> String.slice(0, 100)

  defp mark(%{id: id, site_id: site_id}, changes) do
    for {key, %{connection: %{id: ^id} = connection} = opened} <-
          :ets.match_object(@table, {{site_id, :_}, %{connection: %{id: id}}}) do
      :ets.insert(@table, {key, %{opened | connection: Map.merge(connection, changes)}})
    end

    :ok
  end

  defp kept?(id, :answered, every) do
    key = {:n, id}
    rem(:ets.update_counter(@uses, key, 1, {key, -1}), max(every || 1_000, 1)) == 0
  end

  defp kept?(id, _refused_or_failed, _every) do
    key = {:failed, id, minute()}
    :ets.update_counter(@uses, key, 1, {key, 0}) <= @failed_calls
  end

  defp keep(connection, row, at),
    do: :ets.insert(@uses, {{:call, connection.site_id, make_ref()}, Map.put(row, :at, at)})

  @doc """
  Writes what `used/4` wrote down since the last time: one `:used` update a connection, with the
  time of its last call and whether it was refused, and the sampled calls in one bulk create a
  site. Then forgets the counters of past minutes. The Keeper runs it each minute, in a task.
  """
  @spec flush() :: :ok
  def flush do
    @uses
    |> :ets.select([{{{:used, :_, :_}, :_, :_}, [], [{:element, 1, :"$_"}]}])
    |> Enum.each(&last_use/1)

    @uses
    |> :ets.select([{{{:call, :"$1", :_}, :_}, [], [:"$_"]}])
    |> Enum.flat_map(fn {key, row} -> taken(key, row) end)
    |> Enum.group_by(fn {site_id, _row} -> site_id end, fn {_site_id, row} -> row end)
    |> Enum.each(fn {site_id, rows} -> Calls.record_all(site_id, rows) end)

    :ets.select_delete(@uses, [{{{:failed, :_, :"$1"}, :_}, [{:<, :"$1", minute()}], [true]}])

    :ok
  end

  defp last_use({:used, site_id, id} = key) do
    case :ets.take(@uses, key) do
      [{_key, at, refused?}] ->
        Connection
        |> Ash.Query.filter(id == ^id)
        |> Ash.bulk_update(:used, %{refused: refused?, at: at},
          tenant: site_id,
          authorize?: false,
          strategy: [:stream],
          notify?: true,
          return_errors?: false
        )

      [] ->
        :ok
    end
  end

  defp taken({:call, site_id, _ref} = key, row) do
    case :ets.take(@uses, key) do
      [_taken] -> [{site_id, row}]
      [] -> []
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
         gettext("The connection \"{$name}\" has ended.", name: to_string(connection.name))}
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
