# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.PurgeTest do
  @moduledoc """
  The nightly purge of saved receipts (#81): the rows older than the site's "Keep agent receipts
  for" (7 days unless set, 1 to 90) and the oldest over the cap of 50,000 go, a slice of at most
  1,000 at a time, outside a transaction, and another site's rows stay.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Receipt
  alias MishkaAutomation.Resources.Actions.PurgeReceipts
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Test.Receipts, as: Fixture

  @engine %{private: %{ash_oban?: true}}

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    {:ok, site_id, row} = site.id |> Fixture.public() |> MishkaAutomation.Receipts.input()
    %{site: site, row: Map.delete(row, :receipt_id), site_id: site_id}
  end

  # Saves `count` receipts that finished `days_ago` days ago, through the writer's own action in
  # one bulk create.
  defp seed!(%{row: row, site: site}, count, days_ago) do
    at = DateTime.add(DateTime.utc_now(), -days_ago, :day)

    1..count
    |> Stream.map(fn index ->
      finished = DateTime.add(at, -index, :millisecond)

      Map.merge(row, %{
        receipt_id: "rcpt_" <> String.downcase(Ecto.UUID.generate() |> String.replace("-", "")),
        finished_at: finished,
        evidence_at: finished,
        stages: []
      })
    end)
    |> Ash.bulk_create(Receipt, :save,
      tenant: site.id,
      authorize?: false,
      batch_size: 2_500,
      return_records?: false,
      return_errors?: true
    )
    |> then(fn result -> assert %Ash.BulkResult{status: :success} = result end)
  end

  defp count(site), do: Ash.count!(Receipt, tenant: site.id, authorize?: false)

  defp purge!(site),
    do: MishkaAutomation.purge_receipts!(tenant: site.id, context: @engine)

  test "the purge keeps the site's days, 7 when nothing is set", ctx do
    seed!(ctx, 3, 2)
    seed!(ctx, 4, 10)
    seed!(ctx, 5, 40)

    assert purge!(ctx.site) == 9
    assert count(ctx.site) == 3

    seed!(ctx, 4, 10)
    seed!(ctx, 5, 40)
    Fixture.setting!(ctx.site.id, SiteLimits.receipt_key(), 30)
    assert SiteLimits.receipt_days(ctx.site.id) == 30

    assert purge!(ctx.site) == 5
    assert count(ctx.site) == 7
  end

  test "another site's receipts stay", ctx do
    other = create_site!()
    Fixture.install!(other.id)
    seed!(ctx, 2, 10)
    seed!(%{ctx | site: other}, 2, 10)

    assert purge!(ctx.site) == 2
    assert count(other) == 2
  end

  test "a person, a master too, may not purge" do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.purge_receipts(actor: admin, tenant: site.id)
  end

  test "the limits row says 1 to 90 days, 7 by default" do
    row = Enum.find(SiteLimits.rows(nil), &(&1.key == SiteLimits.receipt_key()))
    assert %{min: 1, max: 90, default: 7, unit: "days"} = row
  end

  test "100,000 rows: the old ones and those over the cap go in slices of at most 1,000", ctx do
    seed!(ctx, 30_000, 10)
    seed!(ctx, 70_000, 1)
    assert count(ctx.site) == 100_000

    ref = :telemetry_test.attach_event_handlers(self(), [PurgeReceipts.purged_event()])
    site_id = ctx.site.id

    assert purge!(ctx.site) == 50_000
    assert count(ctx.site) == Receipt.cap()

    slices = slices(ref, site_id, [])
    assert Enum.all?(slices, fn {_reason, count} -> count <= PurgeReceipts.slice() end)

    assert slices |> Enum.filter(&(elem(&1, 0) == :age)) |> Enum.map(&elem(&1, 1)) |> Enum.sum() ==
             30_000

    assert slices |> Enum.filter(&(elem(&1, 0) == :cap)) |> Enum.map(&elem(&1, 1)) |> Enum.sum() ==
             20_000

    assert length(slices) == 50

    oldest = Receipt |> Ash.Query.sort(finished_at: :asc) |> Ash.Query.limit(1)
    [kept] = Ash.read!(oldest, tenant: site_id, authorize?: false)
    assert DateTime.diff(DateTime.utc_now(), kept.finished_at, :day) < 7
  end

  defp slices(ref, site_id, acc) do
    receive do
      {[:mishka_cms, :automation_receipts, :purged], ^ref, %{count: count},
       %{site_id: ^site_id, reason: reason}} ->
        slices(ref, site_id, [{reason, count} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
