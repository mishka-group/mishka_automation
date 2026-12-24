# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.PurgeReceipts do
  @moduledoc """
  The `:purge` action of `MishkaAutomation.Receipt`, run every night for each active site by
  AshOban, in this order:

    1. counts the receipts by the hour (`MishkaAutomation.Receipts.Counts.roll_up/2`), so nothing
       is removed uncounted;
    2. removes the receipts that finished before its
       `MishkaAutomation.Settings.SiteLimits.receipt_days/1`, then the oldest of those over
       `MishkaAutomation.Receipt.cap/0`;
    3. removes the evidence of those left that are older than
       `MishkaAutomation.Settings.SiteLimits.receipt_evidence_days/1` (`MishkaAutomation.Receipts.Evidence`);
    4. logs how many are left and how large they are.

  It answers how many receipts went.

  It works a slice at a time, outside a transaction: one short read finds the `slice/0`-th oldest
  row left, then one statement deletes the rows up to it, a range of the `(site_id, finished_at)`
  index. Each statement holds its
  rows only while it runs, so a page or the writer never waits on the purge for longer than one
  slice.

  ## Telemetry

    * `[:mishka_cms, :automation_receipts, :purged]` after each slice, with the measurement
      `:count` (receipts removed by it) and the metadata `:site_id` and `:reason` (`:age`, older
      than the site's days, `:cap`, over the cap, or `:evidence`, whose evidence went and whose
      summary stays).
    * `[:mishka_cms, :automation_receipts, :size]` at the end, with the measurements `:rows` and
      `:bytes` (of the rows themselves, without the indexes) and the metadata `:site_id`.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query
  require Logger

  alias MishkaAutomation.Receipt
  alias MishkaAutomation.Receipts.{Counts, Evidence}
  alias MishkaAutomation.Settings.SiteLimits

  @size [:mishka_cms, :automation_receipts, :size]
  @purged [:mishka_cms, :automation_receipts, :purged]
  @slice 1_000

  @doc "The telemetry event of a slice, see the moduledoc."
  @spec purged_event() :: [atom()]
  def purged_event, do: @purged

  @doc "The telemetry event of what a site keeps after its purge, see the moduledoc."
  @spec size_event() :: [atom()]
  def size_event, do: @size

  @doc "How many receipts one slice removes at most."
  @spec slice() :: pos_integer()
  def slice, do: @slice

  @doc """
  Deletes the rows `query` keeps in one statement, through the resource's `:purged`, and answers
  how many went. The purge of the searches deletes its slices with it too.
  """
  @spec destroy_slice(Ash.Query.t(), String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def destroy_slice(query, site_id) do
    query
    |> Ash.bulk_destroy(:purged, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic],
      select: [:id],
      return_records?: true,
      return_errors?: true
    )
    |> changed()
  end

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    now = DateTime.utc_now()
    before = &DateTime.add(now, -&1, :day)
    aged = Ash.Query.filter(Receipt, finished_at < ^before.(SiteLimits.receipt_days(site_id)))
    whole_before = before.(SiteLimits.receipt_evidence_days(site_id))

    whole = Ash.Query.filter(Receipt, is_nil(thinned_at) and finished_at < ^whole_before)

    with {:ok, _counted} <- Counts.roll_up(site_id, now),
         {:ok, aged} <- slices(site_id, :age, aged),
         {:ok, over} <- over_cap(site_id),
         {:ok, _thinned} <- slices(site_id, {:evidence, whole_before}, whole) do
      measure(site_id)
      {:ok, aged + over}
    end
  end

  # What is left after the night: one read of the site's rows.
  defp measure(site_id) do
    repo = AshPostgres.DataLayer.Info.repo(Receipt, :read)

    %{rows: [[rows, bytes]]} =
      repo.query!(
        "SELECT count(*), coalesce(sum(pg_column_size(r.*)), 0)::bigint FROM mishka_automation_receipts AS r WHERE r.site_id = $1",
        [Ecto.UUID.dump!(site_id)]
      )

    :telemetry.execute(@size, %{rows: rows, bytes: bytes}, %{site_id: site_id})
    Logger.info("site #{site_id} keeps #{rows} agent receipts, #{bytes} bytes")
  end

  defp over_cap(site_id) do
    case Ash.count(Receipt, tenant: site_id, authorize?: false) do
      {:ok, count} when count > 0 -> slices(site_id, :cap, Receipt, count - Receipt.cap())
      {:ok, _none} -> {:ok, 0}
      {:error, _error} = error -> error
    end
  end

  defp slices(site_id, reason, query, left \\ :all, done \\ 0)

  defp slices(_site_id, _reason, _query, left, done) when is_integer(left) and left <= 0,
    do: {:ok, done}

  defp slices(site_id, reason, query, left, done) do
    case remove(site_id, reason, query, take(left)) do
      {:ok, 0} ->
        {:ok, done}

      {:ok, count} ->
        :telemetry.execute(@purged, %{count: count}, %{site_id: site_id, reason: name(reason)})
        slices(site_id, reason, query, less(left, count), done + count)

      {:error, _error} = error ->
        error
    end
  end

  defp name({:evidence, _before}), do: :evidence
  defp name(reason), do: reason

  defp take(:all), do: @slice
  defp take(left), do: min(left, @slice)

  defp less(:all, _count), do: :all
  defp less(left, count), do: left - count

  defp remove(site_id, reason, query, limit) do
    with {:ok, last} <- last_of(site_id, query, limit), do: slice(reason, site_id, query, last)
  end

  defp slice({:evidence, before}, site_id, _query, last),
    do: Evidence.remove(site_id, before, List.first(last))

  defp slice(_reason, site_id, query, last), do: query |> up_to(last) |> destroy_slice(site_id)

  defp changed(%Ash.BulkResult{status: :success, records: records}),
    do: {:ok, length(records || [])}

  defp changed(%Ash.BulkResult{errors: errors}), do: {:error, errors}

  # The `limit`-th oldest row the query keeps, or none when fewer are left: a short walk of the
  # `(site_id, finished_at)` index.
  defp last_of(site_id, query, limit) do
    query
    |> Ash.Query.sort(finished_at: :asc, id: :asc)
    |> Ash.Query.select([:id, :finished_at])
    |> Ash.Query.offset(limit - 1)
    |> Ash.Query.limit(1)
    |> Ash.read(tenant: site_id, authorize?: false)
  end

  # The slice is a range of the same index up to that row, so the statement never looks a row up
  # by its key; a key lookup can be planned as a walk of all the site's rows for each one.
  defp up_to(query, []), do: query

  defp up_to(query, [%{finished_at: at, id: id}]) do
    Ash.Query.filter(query, finished_at <= ^at and (finished_at < ^at or id <= ^id))
  end
end
