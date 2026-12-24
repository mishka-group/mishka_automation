# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.CountsTest do
  @moduledoc """
  The counts by the hour (#85): a day's counts equal its rows, survive the purge, are counted again
  when a stage came late, and are read only by who may read the receipts.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{Receipt, ReceiptCount}
  alias MishkaAutomation.Receipts.Counts
  alias MishkaAutomation.Resources.Actions.PurgeReceipts
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomationWeb.Control

  @engine %{private: %{ash_oban?: true}}
  @seen "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00.000000])
    reader = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
    %{site: site, today: today, reader: reader}
  end

  # A receipt that finished `hours` hours before today began.
  defp save!(ctx, hours, opts \\ []) do
    at = DateTime.add(ctx.today, -hours, :hour)
    Fixture.save!(ctx.site.id, Keyword.put(opts, :finished_at, at))
  end

  defp counts(site),
    do:
      ReceiptCount |> Ash.Query.sort(hour: :asc) |> Ash.read!(tenant: site.id, authorize?: false)

  defp total(site), do: site |> counts() |> Enum.sum_by(& &1.count)
  defp purge!(site), do: MishkaAutomation.purge_receipts!(tenant: site.id, context: @engine)

  test "the counts of a day equal its rows, by operation, status and hour", ctx do
    save!(ctx, 5)
    save!(ctx, 5)
    save!(ctx, 5, failed: true)
    save!(ctx, 5, operation: "shop:order:pay")
    save!(ctx, 9)
    save!(ctx, 0)

    assert {:ok, 4} = Counts.roll_up(ctx.site.id, DateTime.utc_now())

    rows =
      Receipt
      |> Ash.Query.filter(finished_at < ^ctx.today)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.frequencies_by(
        &{&1.operation, &1.status, DateTime.truncate(&1.finished_at, :second)}
      )

    assert Map.new(counts(ctx.site), &{{&1.operation, &1.status, &1.hour}, &1.count}) == rows
    assert Enum.all?(counts(ctx.site), &(&1.median_us == 4_120))
  end

  test "counting again adds nothing, and a status that changed since is counted anew", ctx do
    row = save!(ctx, 30, failed: true)
    save!(ctx, 5)
    assert {:ok, 2} = Counts.roll_up(ctx.site.id, DateTime.utc_now())
    assert {:ok, _again} = Counts.roll_up(ctx.site.id, DateTime.utc_now())
    assert total(ctx.site) == 2

    save!(ctx, 40)
    Ash.Seed.update!(row, %{status: :verified})
    assert {:ok, _again} = Counts.roll_up(ctx.site.id, DateTime.utc_now())
    assert Enum.all?(counts(ctx.site), &(&1.status == :verified))
    assert total(ctx.site) == 3
  end

  test "the numbers stay when the rows are gone, and go after a year", ctx do
    save!(ctx, 24 * 10)
    save!(ctx, 24 * 10, failed: true)
    save!(ctx, 5)

    assert purge!(ctx.site) == 2
    assert total(ctx.site) == 3
    assert purge!(ctx.site) == 0
    assert total(ctx.site) == 3

    later = DateTime.add(DateTime.utc_now(), Counts.days() - 5, :day)
    assert {:ok, _none} = Counts.roll_up(ctx.site.id, later)
    assert total(ctx.site) == 1
  end

  test "an hour the purge cut into keeps its whole count", ctx do
    first = save!(ctx, 20)
    save!(ctx, 20)
    assert {:ok, 1} = Counts.roll_up(ctx.site.id, DateTime.utc_now())
    Ash.destroy!(first, action: :purged, tenant: ctx.site.id, context: @engine)
    assert {:ok, _again} = Counts.roll_up(ctx.site.id, DateTime.utc_now())
    assert total(ctx.site) == 2
  end

  test "the page draws the days from the counts, and today from the receipts", ctx do
    save!(ctx, 24 * 10, failed: true)
    save!(ctx, 5)
    purge!(ctx.site)
    save!(ctx, 5)
    Fixture.save!(ctx.site.id)

    {%{days: days, median: median}, tables} =
      queries(fn -> Control.Receipts.days(ctx.reader, %{}) end)

    assert Enum.sort(tables) == ~w(mishka_automation_receipt_counts mishka_automation_receipts)
    assert length(days) == 30
    assert median == {4_120, 4_120}
    assert %{verified: 1, failed: 0, open: 0} = List.last(days)
    assert %{verified: 2} = Enum.at(days, -2)
    assert Enum.sum_by(days, & &1.failed) == 1

    assert %{days: days} = Control.Receipts.days(ctx.reader, %{op: "no:such:one"})
    assert Enum.sum_by(days, & &1.verified) == 0
  end

  test "who may not read a receipt does not learn how many there were", ctx do
    save!(ctx, 5, visibility: ["admin:dashboard:shop:order"])
    save!(ctx, 5, visibility: [@seen])
    purge!(ctx.site)

    held = ["admin:dashboard:agent:receipts", @seen]
    reader = create_user_with_permissions!(held, site_id: ctx.site.id)
    other = create_user_with_permissions!(["admin:dashboard:*"], site_id: create_site!().id)
    seen = &Enum.sum_by(Control.Receipts.days(&1, %{}).days, fn day -> day.verified end)

    assert seen.(reader) == 1
    assert seen.(other) == 0
    assert seen.(ctx.reader) == 2
    master = create_user_with_permissions!(["admin:dashboard:*"])
    assert seen.(master) >= 2

    assert Enum.sum_by(Control.Receipts.days(master, %{site_id: ctx.site.id}).days, & &1.verified) ==
             2
  end

  test "after its days a receipt keeps its summary and the stage that stopped it", ctx do
    Fixture.setting!(ctx.site.id, SiteLimits.receipt_key(), 90)
    old = save!(ctx, 24 * 31, failed: true)
    fine = save!(ctx, 24 * 31)
    new = save!(ctx, 24 * 29, failed: true)
    ref = :telemetry_test.attach_event_handlers(self(), [PurgeReceipts.size_event()])
    site_id = ctx.site.id

    assert purge!(ctx.site) == 0

    assert %{status: :failed, subject_id: subject_id, thinned_at: %DateTime{}} =
             thin = MishkaAutomation.get_receipt!(old.receipt_id, authorize?: false)

    assert subject_id == old.subject_id
    assert [%{"name" => "db_read_back", "status" => "failed"} = stage] = thin.stages
    refute Map.has_key?(stage, "observed")

    assert %{"stopped_at" => "db_read_back", "evidence_removed_at" => _at} =
             MishkaAutomation.Receipts.public(thin)

    assert MishkaAutomation.get_receipt!(fine.receipt_id, authorize?: false).stages == []
    assert %{thinned_at: nil} = MishkaAutomation.get_receipt!(new.receipt_id, authorize?: false)

    trace = Control.ReceiptTrace.build(thin, "Etc/UTC")
    assert trace.thinned =~ words("The evidence was removed after 31 days.")
    refute Enum.any?(trace.chips, fn {name, _value} -> name == "Stages" end)

    assert_receive {[:mishka_cms, :automation_receipts, :size], ^ref, %{rows: 3, bytes: bytes},
                    %{site_id: ^site_id}}

    assert bytes > 0
  end
end
