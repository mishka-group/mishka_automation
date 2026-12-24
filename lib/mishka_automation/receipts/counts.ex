# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Counts do
  @moduledoc """
  Turns a site's receipts into counts by the hour (`MishkaAutomation.ReceiptCount`), before the
  nightly job removes any (`MishkaAutomation.Resources.Actions.PurgeReceipts`).

  `roll_up/2` counts every whole day (UTC) that is not counted yet, and the last two days again, for
  a stage that came late may have changed a status since. Rows already removed are never counted as
  gone: a night starts no earlier than the oldest receipt left, so an hour counted before is only
  written over while all its receipts are there. Counts older than `days/0` days go.

  ## Telemetry

    * `[:mishka_cms, :automation_receipts, :counted]` once a site is counted, with the measurements
      `:counts` (the lines written) and `:receipts`, and the metadata `:site_id`.
  """

  require Ash.Query

  alias MishkaAutomation.{Receipt, ReceiptCount}

  @counted [:mishka_cms, :automation_receipts, :counted]
  @days 365

  @doc "The telemetry event of a site counted, see the moduledoc."
  @spec counted_event() :: [atom()]
  def counted_event, do: @counted

  @doc "How many days a count is kept."
  @spec days() :: pos_integer()
  def days, do: @days

  @doc "Counts the receipts of `site_id` up to the start of the day of `now`; answers the lines written."
  @spec roll_up(String.t(), DateTime.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def roll_up(site_id, now) do
    until = day(DateTime.to_date(now))
    site = Ecto.UUID.dump!(site_id)

    Ash.transact([Receipt, ReceiptCount], fn ->
      forget(site, day(Date.add(DateTime.to_date(now), -@days)))

      case from(site_id, until) do
        nil -> 0
        from -> count(site_id, site, from, until)
      end
    end)
  end

  # The hour to count from, nil when no whole day has a receipt.
  defp from(site_id, until) do
    with %{finished_at: oldest} <- edge(Receipt, :finished_at, :asc, site_id),
         from = start(site_id, hour(oldest), DateTime.add(until, -2, :day)),
         true <- DateTime.before?(from, until) do
      from
    else
      _nothing -> nil
    end
  end

  defp start(site_id, oldest, again) do
    case edge(ReceiptCount, :hour, :desc, site_id) do
      nil ->
        oldest

      %{hour: last} ->
        last = last |> DateTime.to_date() |> day()
        Enum.max([Enum.min([last, again], DateTime), whole(site_id, oldest)], DateTime)
    end
  end

  # An hour that was counted and is the oldest left may have lost receipts since, so it stays as it
  # was counted.
  defp whole(site_id, oldest) do
    counted = Ash.Query.filter(ReceiptCount, hour == ^oldest)

    case Ash.exists?(counted, tenant: site_id, authorize?: false) do
      true -> DateTime.add(oldest, 1, :hour)
      false -> oldest
    end
  end

  defp count(site_id, site, from, until) do
    query!(
      "DELETE FROM mishka_automation_receipt_counts WHERE site_id = $1 AND hour >= $2 AND hour < $3",
      [site, from, until]
    )

    %{rows: rows} =
      query!(
        """
        INSERT INTO mishka_automation_receipt_counts
          (id, site_id, hour, operation, status, visibility, count, median_us)
        SELECT gen_random_uuid(), site_id, date_trunc('hour', finished_at), operation, status,
          visibility, count(*), percentile_cont(0.5) WITHIN GROUP (ORDER BY elapsed_us)
        FROM mishka_automation_receipts
        WHERE site_id = $1 AND finished_at >= $2 AND finished_at < $3
        GROUP BY site_id, date_trunc('hour', finished_at), operation, status, visibility
        RETURNING count
        """,
        [site, from, until]
      )

    receipts = rows |> List.flatten() |> Enum.sum()
    :telemetry.execute(@counted, %{counts: length(rows), receipts: receipts}, %{site_id: site_id})
    length(rows)
  end

  defp forget(site, before) do
    query!("DELETE FROM mishka_automation_receipt_counts WHERE site_id = $1 AND hour < $2", [
      site,
      before
    ])
  end

  # One row of the index the field is in.
  defp edge(resource, field, order, site_id) do
    resource
    |> Ash.Query.sort([{field, order}])
    |> Ash.Query.select([field])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  # The columns hold UTC with no zone.
  defp query!(sql, params) do
    params =
      Enum.map(params, fn
        %DateTime{} = at -> DateTime.to_naive(at)
        value -> value
      end)

    AshPostgres.DataLayer.Info.repo(ReceiptCount, :mutate).query!(sql, params)
  end

  defp day(date), do: DateTime.new!(date, ~T[00:00:00])
  defp hour(at), do: %{at | minute: 0, second: 0, microsecond: {0, 0}}
end
