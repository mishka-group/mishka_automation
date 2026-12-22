# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.PurgeReceipts do
  @moduledoc """
  The `:purge` action of `MishkaAutomation.Receipt`, run every night for each active site by
  AshOban: removes the site's receipts that finished before its
  `MishkaAutomation.Settings.SiteLimits.receipt_days/1`, then the oldest of those over
  `MishkaAutomation.Receipt.cap/0`. It answers how many went.

  It works a slice at a time, outside a transaction: one short read finds the `slice/0`-th oldest
  row left, then one statement deletes the rows up to it, a range of the `(site_id, finished_at)`
  index. Each statement holds its
  rows only while it runs, so a page or the writer never waits on the purge for longer than one
  slice.

  ## Telemetry

    * `[:mishka_cms, :automation_receipts, :purged]` after each slice, with the measurement
      `:count` (receipts removed by it) and the metadata `:site_id` and `:reason` (`:age`, older
      than the site's days, or `:cap`, over the cap).
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.Receipt

  @purged [:mishka_cms, :automation_receipts, :purged]
  @slice 1_000

  @doc "The telemetry event of a slice, see the moduledoc."
  @spec purged_event() :: [atom()]
  def purged_event, do: @purged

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
    |> case do
      %Ash.BulkResult{status: :success, records: records} -> {:ok, length(records || [])}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  @impl Ash.Resource.Actions.Implementation
  def run(input, _opts, context) do
    site_id = input.tenant || context.tenant
    days = MishkaAutomation.Settings.SiteLimits.receipt_days(site_id)
    before = DateTime.add(DateTime.utc_now(), -days, :day)

    with {:ok, aged} <- slices(site_id, :age, Ash.Query.filter(Receipt, finished_at < ^before)),
         {:ok, over} <- over_cap(site_id) do
      {:ok, aged + over}
    end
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
    case remove(site_id, query, take(left)) do
      {:ok, 0} ->
        {:ok, done}

      {:ok, count} ->
        :telemetry.execute(@purged, %{count: count}, %{site_id: site_id, reason: reason})
        slices(site_id, reason, query, less(left, count), done + count)

      {:error, _error} = error ->
        error
    end
  end

  defp take(:all), do: @slice
  defp take(left), do: min(left, @slice)

  defp less(:all, _count), do: :all
  defp less(left, count), do: left - count

  defp remove(site_id, query, limit) do
    with {:ok, last} <- last_of(site_id, query, limit) do
      query |> up_to(last) |> destroy_slice(site_id)
    end
  end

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
