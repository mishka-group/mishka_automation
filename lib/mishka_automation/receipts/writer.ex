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
  has not installed Automation, is left out (`MishkaAutomation.Receipts.input/1`).

  Evidence that came late is merged into the saved row, never written over it
  (`MishkaAutomation.Receipts.Merge`): a newer copy of a receipt (`hand_over/3` with `:late`), and one
  stage that another node saw (`report/3`, `MishkaAutomation.Receipts.FarJobs`). Both are one locked
  read of their rows and one save a site, in one transaction, so two nodes that merge the same
  receipt wait for each other; a batch with no late evidence reads nothing. A report whose receipt is
  not saved yet waits: it is tried again every `retry_ms`, and dropped and counted after `wait_ms`.

  A batch that was saved is then told as a CMS event (`MishkaAutomation.Receipts.Finished`), from a task.

  ## Options

    * `:name` - the registered name (`#{inspect(__MODULE__)}`).
    * `:rows`, `:flush_ms`, `:mailbox` - the batch's rows (100), its longest wait (1,000 ms) and
      the receipts the mailbox may hold before one is dropped (1,000).
    * `:retry_ms`, `:wait_ms` - how often a report that waits is tried (5 seconds), and how long it
      waits (30 seconds).
    * `:far_jobs` - whether it hears the jobs of other nodes' receipts; the node's own writer does.

  The app config
      `config :mishka_automation, #{inspect(__MODULE__)}, ...` sets the node's writer.

  ## Telemetry

    * `[:mishka_cms, :automation_receipts, :saved]` after a site's batch is saved, with the
      measurement `:count` and the metadata `:site_id`, `:receipt_ids` and `:writer` (its name).
    * `[:mishka_cms, :automation_receipts, :dropped]` when receipts are not saved, with the
      measurement `:count` and the metadata `:writer` and `:reason`: `:full` (the mailbox was full,
      also `:site_id: nil`), `:refused` (the batch of `:site_id` failed; the reason is logged) or
      `:unmatched` (a report that waited for its receipt in vain).
  """

  use GenServer

  require Logger

  alias MishkaAutomation.{Receipt, Receipts}
  alias MishkaAutomation.Receipts.{FarJobs, Finished, Merge}

  @saved [:mishka_cms, :automation_receipts, :saved]
  @dropped [:mishka_cms, :automation_receipts, :dropped]
  @defaults [rows: 100, flush_ms: 1_000, mailbox: 1_000, retry_ms: 5_000, wait_ms: 30_000]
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
  counted when the writer's mailbox is full or no writer runs. Answers `:ok` or `:dropped`. `copy` is
  `:late` for a newer copy of one it was handed before, else `:first`.
  """
  @spec hand_over(map(), atom(), :first | :late) :: :ok | :dropped
  def hand_over(receipt, name \\ __MODULE__, copy \\ :first),
    do: push({:receipt, receipt, copy}, name)

  @doc """
  Hands the writer `name` one stage of the receipt `id` that this node saw and the node that ran the
  operation cannot, as `MishkaCmsCore.Agent.Receipt.to_public/1` writes a stage. Without waiting, as
  `hand_over/3`.
  """
  @spec report(String.t(), map(), atom()) :: :ok | :dropped
  def report(id, stage, name \\ __MODULE__), do: push({:report, id, stage}, name)

  defp push(message, name) do
    with pid when is_pid(pid) <- Process.whereis(name),
         %{mailbox: mailbox} <- :persistent_term.get({__MODULE__, name}, nil),
         {:message_queue_len, waiting} when waiting < mailbox <-
           Process.info(pid, :message_queue_len) do
      send(pid, message)
      :ok
    else
      {:message_queue_len, _full} -> drop(name)
      _no_writer -> :dropped
    end
  end

  defp drop(name) do
    %{counter: counter, warned: warned} = :persistent_term.get({__MODULE__, name})
    dropped_now(name, 1, :full)
    warn(name, counter, warned)
    :dropped
  end

  defp dropped_now(name, count, reason) do
    %{counter: counter} = :persistent_term.get({__MODULE__, name})
    :counters.add(counter, 1, count)
    :telemetry.execute(@dropped, %{count: count}, %{writer: name, reason: reason, site_id: nil})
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

    if Keyword.get(opts, :far_jobs, name == __MODULE__), do: FarJobs.attach(name)

    {:ok,
     opts
     |> Keyword.take([:name, :rows, :flush_ms, :retry_ms, :wait_ms])
     |> Map.new()
     |> Map.merge(%{held: [], reports: [], count: 0, timer: nil, waiting: [], retry: nil})}
  end

  defp config, do: Application.get_env(:mishka_automation, __MODULE__, [])

  @impl GenServer
  def handle_info({:receipt, receipt, copy}, state) do
    new_state = held(%{state | held: [{receipt, copy} | state.held]})
    {:noreply, new_state}
  end

  def handle_info({:report, id, stage}, state) do
    until = System.monotonic_time(:millisecond) + state.wait_ms
    new_state = held(%{state | reports: [{id, stage, until} | state.reports]})
    {:noreply, new_state}
  end

  def handle_info(:flush, state) do
    new_state = save(%{state | timer: nil})
    {:noreply, new_state}
  end

  # What waits is tried again with whatever came meanwhile.
  def handle_info(:retry, state) do
    new_state = save(%{state | retry: nil, reports: state.reports ++ state.waiting, waiting: []})
    {:noreply, new_state}
  end

  defp held(%{count: count} = state) do
    held = %{state | count: count + 1}

    cond do
      held.count >= held.rows -> save(held)
      is_nil(held.timer) -> %{held | timer: Process.send_after(self(), :flush, held.flush_ms)}
      true -> held
    end
  end

  @impl GenServer
  def handle_call(:flush, _from, state) do
    {result, new_state} = save_with_result(state)
    {:reply, result, new_state}
  end

  @impl GenServer
  def terminate(_reason, state) do
    FarJobs.detach(state.name)
    save(%{state | reports: state.reports ++ state.waiting})
    :persistent_term.erase({__MODULE__, state.name})
  end

  defp save(state), do: state |> save_with_result() |> elem(1)

  # The first copies go first, so a report that came before its receipt finds the row.
  defp save_with_result(state) do
    if state.timer, do: Process.cancel_timer(state.timer)
    {kept, skipped} = state.held |> Enum.reverse() |> copies()
    {late, first} = kept |> Map.values() |> Enum.split_with(&(&1.copy == :late))

    result =
      first
      |> Enum.group_by(& &1.site_id, & &1.row)
      |> Enum.reduce(%{saved: 0, skipped: skipped, refused: 0}, &saved(&1, &2, state.name))

    {result, left} = merge(late, Enum.reverse(state.reports), result, state.name)
    {result, wait(%{state | held: [], reports: [], count: 0, timer: nil}, left)}
  end

  # One copy a receipt: the one with the newest evidence, the later one when two say the same. It
  # is late when one of them is, for the row may be there then.
  defp copies(receipts) do
    Enum.reduce(receipts, {%{}, 0}, fn {receipt, copy}, {kept, skipped} ->
      case Receipts.input(receipt) do
        {:ok, site_id, row} ->
          new = %{site_id: site_id, row: row, copy: copy}
          {Map.update(kept, row.receipt_id, new, &newer(&1, new)), skipped}

        :skip ->
          {kept, skipped + 1}
      end
    end)
  end

  defp newer(kept, new) do
    copy = if :late in [kept.copy, new.copy], do: :late, else: :first
    newest = if kept.row.evidence_at > new.row.evidence_at, do: kept, else: new
    %{newest | copy: copy}
  end

  defp saved({site_id, rows}, result, name),
    do: rows |> store(site_id) |> outcome(site_id, rows, name, result)

  defp store(rows, site_id) do
    Ash.bulk_create(rows, Receipt, :save,
      tenant: site_id,
      context: @engine,
      notify?: true,
      return_records?: false,
      return_errors?: true,
      batch_size: 100
    )
  end

  # The late copies and the reports put on their saved rows, which stay locked until they are
  # written; answers the result with them and the reports whose receipt is not there yet.
  defp merge([], [], result, _name), do: {result, []}

  defp merge(late, reports, result, name) do
    case Ash.transact([Receipt], fn -> merged(late, reports) end) do
      {:ok, {written, there}} ->
        {
          Enum.reduce(written, result, fn {site_id, rows, bulk}, result ->
            outcome(bulk, site_id, rows, name, result)
          end),
          Enum.reject(reports, fn {id, _stage, _until} -> id in there end)
        }

      {:error, error} ->
        {refused(result, length(late), error, name, nil), reports}
    end
  end

  defp merged(late, reports) do
    ids = Enum.map(late, & &1.row.receipt_id) ++ Enum.map(reports, &elem(&1, 0))

    with {:ok, saved} <- locked(ids) do
      rows = late |> Enum.reduce(saved, &copied/2) |> reported(reports)
      written = for {site_id, rows} <- changed(rows), do: {site_id, rows, store(rows, site_id)}
      {written, rows |> Map.keys() |> MapSet.new()}
    end
  end

  # In the order of their ids, so two nodes that merge the same receipts never lock crosswise.
  defp locked(ids) do
    Receipt
    |> Ash.Query.for_read(:by_receipt_ids, %{receipt_ids: Enum.uniq(ids)})
    |> Ash.Query.lock(:for_update)
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, rows} -> {:ok, Map.new(rows, &{&1.receipt_id, there(&1)})}
      {:error, error} -> {:error, error}
    end
  end

  defp there(row),
    do: %{site_id: row.site_id, row: Map.take(row, Receipt.saved_fields()), changed?: false}

  defp copied(%{site_id: site_id, row: row}, rows) do
    new = %{site_id: site_id, row: row, changed?: true}
    Map.update(rows, row.receipt_id, new, &%{new | row: Merge.copy(&1.row, row)})
  end

  defp reported(rows, reports) do
    Enum.reduce(reports, rows, fn {id, stage, _until}, rows ->
      with %{row: row} = there <- rows[id],
           %{} = merged <- Merge.report(row, stage, to_string(node())) do
        Map.put(rows, id, %{there | row: merged, changed?: true})
      else
        _nothing_to_say -> rows
      end
    end)
  end

  defp changed(rows) do
    rows
    |> Map.values()
    |> Enum.filter(& &1.changed?)
    |> Enum.group_by(& &1.site_id, & &1.row)
  end

  # The reports with no receipt yet wait for their next try, those that waited long enough go.
  defp wait(state, []), do: state

  defp wait(state, left) do
    now = System.monotonic_time(:millisecond)
    {waiting, gone} = Enum.split_with(left, fn {_id, _stage, until} -> until > now end)
    if gone != [], do: dropped_now(state.name, length(gone), :unmatched)

    case waiting do
      [] -> state
      waiting -> retry(%{state | waiting: state.waiting ++ waiting})
    end
  end

  defp retry(%{retry: nil} = state),
    do: %{state | retry: Process.send_after(self(), :retry, state.retry_ms)}

  defp retry(state), do: state

  defp outcome(%Ash.BulkResult{error_count: failed} = bulk, site_id, rows, name, result) do
    kept = length(rows) - failed
    # One refused row refuses its batch, so nothing is told of it.
    if failed == 0, do: Finished.tell(rows, site_id)

    if kept > 0 do
      ids = Enum.map(rows, & &1.receipt_id)

      :telemetry.execute(@saved, %{count: kept}, %{
        site_id: site_id,
        receipt_ids: ids,
        writer: name
      })
    end

    error = bulk.errors |> List.wrap() |> List.first()
    refused(%{result | saved: result.saved + kept}, failed, error, name, site_id)
  end

  defp refused(result, 0, _error, _name, _site_id), do: result

  defp refused(result, failed, error, name, site_id) do
    Logger.warning(
      "#{failed} agent receipts of site #{site_id || "any"} were not saved, first: #{sentence(error)}"
    )

    :telemetry.execute(@dropped, %{count: failed}, %{
      site_id: site_id,
      writer: name,
      reason: :refused
    })

    %{result | refused: result.refused + failed}
  end

  defp sentence(nil), do: "none"
  defp sentence(error), do: error |> Ash.Error.to_error_class() |> Exception.message()
end
