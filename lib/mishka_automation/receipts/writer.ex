# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Writer do
  @moduledoc """
  The one process per node that saves agent receipts (`MishkaAutomation.Receipt`) in batches.

  `hand_over/2` is all the plugin on the core's event does (`MishkaAutomation.Hooks.SaveReceipts`):
  it reads the writer's mailbox length and sends the receipt, with no call, no wait and no query.
  When the mailbox already holds `mailbox` receipts, the receipt is dropped and counted
  (`dropped/1`), and a warning is logged at most once a minute, so a writer that falls behind
  holds a bounded number of receipts and never slows the operation that made them.

  The writer collects what arrives for at most `flush_ms` (1 second) or `rows` receipts (100),
  whichever comes first, then saves them: the receipts of each site with one
  `Ash.bulk_create/4` of `:save`, an upsert by `receipt_id`. Of several copies of one receipt in a
  batch only the one with the newest evidence is kept. A receipt with no site, or of a site that
  has not installed Automation, is left out (`MishkaAutomation.Receipts.input/1`). A batch that was
  saved is then told as a CMS event (`MishkaAutomation.Receipts.Finished`), from a task.

  ## Options

    * `:name` - the registered name (`#{inspect(__MODULE__)}`).
    * `:rows`, `:flush_ms`, `:mailbox` - the batch's rows (100), its longest wait (1,000 ms) and
      the receipts the mailbox may hold before one is dropped (1,000). The app config
      `config :mishka_automation, #{inspect(__MODULE__)}, ...` sets the node's writer.

  ## Telemetry

    * `[:mishka_cms, :automation_receipts, :saved]` after a site's batch is saved, with the
      measurement `:count` and the metadata `:site_id`, `:receipt_ids` and `:writer` (its name).
    * `[:mishka_cms, :automation_receipts, :dropped]` when receipts are not saved, with the
      measurement `:count` and the metadata `:writer` and `:reason`: `:full` (the mailbox was full,
      also `:site_id: nil`) or `:refused` (the batch of `:site_id` failed; the reason is logged).
  """

  use GenServer

  require Logger

  alias MishkaAutomation.{Receipt, Receipts}
  alias MishkaAutomation.Receipts.Finished

  @saved [:mishka_cms, :automation_receipts, :saved]
  @dropped [:mishka_cms, :automation_receipts, :dropped]
  @defaults [rows: 100, flush_ms: 1_000, mailbox: 1_000]
  @warn_every 60
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a saved batch, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The telemetry event of receipts not saved, see the moduledoc."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @doc "Starts a writer, see the moduledoc's options."
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, Keyword.put(opts, :name, name), name: name)
  end

  @doc """
  Hands the public receipt `receipt` to the writer `name` without waiting: sent, or dropped and
  counted when the writer's mailbox is full or no writer runs. Answers `:ok` or `:dropped`.
  """
  @spec hand_over(map(), atom()) :: :ok | :dropped
  def hand_over(receipt, name \\ __MODULE__) do
    with pid when is_pid(pid) <- Process.whereis(name),
         %{mailbox: mailbox} <- :persistent_term.get({__MODULE__, name}, nil),
         {:message_queue_len, waiting} when waiting < mailbox <-
           Process.info(pid, :message_queue_len) do
      send(pid, {:receipt, receipt})
      :ok
    else
      {:message_queue_len, _full} -> drop(name)
      _no_writer -> :dropped
    end
  end

  defp drop(name) do
    %{counter: counter, warned: warned} = :persistent_term.get({__MODULE__, name})
    :counters.add(counter, 1, 1)
    :telemetry.execute(@dropped, %{count: 1}, %{writer: name, reason: :full, site_id: nil})
    warn(name, counter, warned)
    :dropped
  end

  # One process wins the minute's warning: the one whose compare-exchange moves the clock on.
  defp warn(name, counter, warned) do
    now = System.monotonic_time(:second)
    last = :atomics.get(warned, 1)

    if now - last >= @warn_every and :atomics.compare_exchange(warned, 1, last, now) == :ok do
      Logger.warning(
        "agent receipts are being dropped: #{inspect(name)} is behind (#{:counters.get(counter, 1)} dropped so far)"
      )
    end
  end

  @doc "How many receipts the writer `name` dropped since it started."
  @spec dropped(atom()) :: non_neg_integer()
  def dropped(name \\ __MODULE__) do
    case :persistent_term.get({__MODULE__, name}, nil) do
      %{counter: counter} -> :counters.get(counter, 1)
      nil -> 0
    end
  end

  @doc """
  Saves what the writer `name` holds now and answers `%{saved: n, skipped: n, refused: n}`: a sync
  call for IEx and tests, never for the path of an operation.
  """
  @spec flush(atom()) :: map()
  def flush(name \\ __MODULE__), do: GenServer.call(name, :flush)

  @impl GenServer
  def init(opts) do
    opts = Keyword.merge(@defaults, Keyword.merge(config(), opts))
    name = Keyword.fetch!(opts, :name)
    warned = :atomics.new(1, signed: true)
    :atomics.put(warned, 1, System.monotonic_time(:second) - @warn_every)

    :persistent_term.put({__MODULE__, name}, %{
      counter: :counters.new(1, [:write_concurrency]),
      warned: warned,
      mailbox: opts[:mailbox]
    })

    Process.flag(:trap_exit, true)

    {:ok,
     %{name: name, rows: opts[:rows], flush_ms: opts[:flush_ms], held: [], count: 0, timer: nil}}
  end

  defp config, do: Application.get_env(:mishka_automation, __MODULE__, [])

  @impl GenServer
  def handle_info({:receipt, receipt}, state) do
    held = %{state | held: [receipt | state.held], count: state.count + 1}

    new_state =
      cond do
        held.count >= held.rows -> save(held)
        is_nil(held.timer) -> %{held | timer: Process.send_after(self(), :flush, held.flush_ms)}
        true -> held
      end

    {:noreply, new_state}
  end

  def handle_info(:flush, state) do
    new_state = save(%{state | timer: nil})
    {:noreply, new_state}
  end

  @impl GenServer
  def handle_call(:flush, _from, state) do
    {result, new_state} = save_with_result(state)
    {:reply, result, new_state}
  end

  @impl GenServer
  def terminate(_reason, state) do
    save(state)
    :persistent_term.erase({__MODULE__, state.name})
  end

  defp save(state), do: state |> save_with_result() |> elem(1)

  defp save_with_result(state) do
    if state.timer, do: Process.cancel_timer(state.timer)

    result =
      state.held
      |> Enum.reverse()
      |> batches()
      |> Enum.reduce(%{saved: 0, skipped: 0, refused: 0}, &saved(&1, &2, state.name))

    {result, %{state | held: [], count: 0, timer: nil}}
  end

  # Each site's receipts, one copy per receipt: the one with the newest evidence, the later one
  # when two say the same.
  defp batches(receipts) do
    {kept, skipped} =
      Enum.reduce(receipts, {%{}, 0}, fn receipt, {kept, skipped} ->
        case Receipts.input(receipt) do
          {:ok, site_id, row} ->
            new = {site_id, row, Finished.origin(receipt)}
            {Map.update(kept, row.receipt_id, new, &newer(&1, new)), skipped}

          :skip ->
            {kept, skipped + 1}
        end
      end)

    by_site =
      kept
      |> Map.values()
      |> Enum.group_by(&elem(&1, 0), fn {_site_id, row, origin} -> {row, origin} end)

    [{:skipped, skipped} | Enum.to_list(by_site)]
  end

  defp newer({_site_id, held, _origin} = kept, {_same_site, row, _same_origin} = new) do
    case held.evidence_at > row.evidence_at do
      true -> kept
      false -> new
    end
  end

  defp saved({:skipped, count}, result, _name), do: %{result | skipped: result.skipped + count}

  defp saved({site_id, told}, result, name) do
    rows = Enum.map(told, &elem(&1, 0))

    rows
    |> Ash.bulk_create(Receipt, :save,
      tenant: site_id,
      context: @engine,
      notify?: true,
      return_records?: false,
      return_errors?: true,
      batch_size: 100
    )
    |> tap(&tell(&1, told, site_id))
    |> outcome(site_id, rows, name, result)
  end

  # One refused row refuses its batch, so nothing is told of it.
  defp tell(%Ash.BulkResult{error_count: 0}, told, site_id), do: Finished.tell(told, site_id)
  defp tell(_refused, _told, _site_id), do: :ok

  defp outcome(%Ash.BulkResult{error_count: failed} = bulk, site_id, rows, name, result) do
    kept = length(rows) - failed

    if kept > 0 do
      ids = Enum.map(rows, & &1.receipt_id)

      :telemetry.execute(@saved, %{count: kept}, %{
        site_id: site_id,
        receipt_ids: ids,
        writer: name
      })
    end

    if failed > 0 do
      Logger.warning(
        "#{failed} agent receipts of site #{site_id} were not saved, first: #{first_error(bulk.errors)}"
      )

      :telemetry.execute(@dropped, %{count: failed}, %{
        site_id: site_id,
        writer: name,
        reason: :refused
      })
    end

    %{result | saved: result.saved + kept, refused: result.refused + failed}
  end

  defp first_error([error | _rest]), do: Exception.message(Ash.Error.to_error_class(error))
  defp first_error(_none), do: "none"
end
