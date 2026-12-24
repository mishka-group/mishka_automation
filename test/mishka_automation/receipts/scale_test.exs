# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.ScaleTest do
  @moduledoc """
  The receipts of a busy server (#85): `RECEIPT_ROWS` rows (5,000,000) of 100 sites, 50,000 a site, its
  cap, over the last 9 days. It times a batch of the writer, a page of the log, the bars of 30 days
  and one site's whole night (counted, purged by age, old evidence removed, measured), and prints them.
  What it asserts does not move with how busy the machine is: the night removes the old rows of its
  own site, no other's, and the next one nothing. Excluded by default; it needs about 1 KB of disk a row. Run it alone:

      mix test test/mishka_automation/receipts/scale_test.exs --include scale
  """
  use MishkaAutomation.Test.Case, async: false

  @moduletag :scale
  @moduletag timeout: :infinity

  alias MishkaAutomation.{ReceiptCount, Repo}
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomationWeb.Control

  @rows "RECEIPT_ROWS" |> System.get_env("5000000") |> String.to_integer()
  @sites 100

  setup do
    sites = for _ <- 1..@sites, do: create_site!()
    a_site = div(@rows, @sites)

    for site <- sites do
      Fixture.install!(site.id)
      row = Fixture.save!(site.id)

      Repo.query!(
        """
        INSERT INTO mishka_automation_receipts (id, site_id, receipt_id, operation, subject_id, actor_kind,
          source, status, required, visibility, stages, started_at, finished_at, elapsed_us, evidence_at,
          node, saved_at, updated_at)
        SELECT gen_random_uuid(), site_id, 'rcpt_' || replace(gen_random_uuid()::text, '-', ''),
          'shop:thing' || (n % 40) || ':act', gen_random_uuid()::text, actor_kind, source,
          CASE WHEN n % 50 = 0 THEN 'failed' ELSE 'verified' END, required, visibility, stages,
          at, at, 1000 + n % 9000, at, node, at, at
        FROM mishka_automation_receipts, generate_series(1, $2::int) AS n,
          LATERAL (SELECT (now() AT TIME ZONE 'utc') - n * interval '9 days' / $2::int AS at) AS t
        WHERE id = $1
        """,
        [Ecto.UUID.dump!(row.id), a_site - 1],
        timeout: :infinity
      )
    end

    Repo.query!("ANALYZE mishka_automation_receipts", [], timeout: :infinity)
    site = Enum.at(sites, 50)
    reader = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
    %{site: site, other: hd(sites), reader: reader, a_site: a_site}
  end

  defp timed(what, fun) do
    {us, answer} = :timer.tc(fun)
    IO.puts("#{String.pad_trailing(what, 44)} #{Float.round(us / 1000, 1)} ms")
    answer
  end

  defp size(name) do
    %{rows: [[bytes]]} = Repo.query!("SELECT #{name}('mishka_automation_receipts')")
    "#{div(bytes, 1_048_576)} MB"
  end

  defp kept(site), do: Ash.count!(MishkaAutomation.Receipt, tenant: site.id, authorize?: false)

  test "the writer, the log and a site's night hold", ctx do
    IO.puts("\n#{@rows} rows, #{size("pg_table_size")}, indexes #{size("pg_indexes_size")}")

    batch =
      for _ <- 1..100 do
        {:ok, _site, row} = ctx.site.id |> Fixture.public() |> MishkaAutomation.Receipts.input()
        row
      end

    timed("the writer saves 100", fn ->
      Ash.bulk_create!(batch, MishkaAutomation.Receipt, :save,
        tenant: ctx.site.id,
        authorize?: false,
        batch_size: 100
      )
    end)

    week = %{since: DateTime.add(DateTime.utc_now(), -7, :day)}

    {rows, true, _keyset} =
      timed("a page of the log, 7 days", fn ->
        Control.Receipts.page(ctx.reader, week, nil, 40)
      end)

    assert length(rows) == 40
    timed("the counts of its controls", fn -> Control.Receipts.counts(ctx.reader, week) end)

    before = kept(ctx.other)
    night = fn -> MishkaAutomation.purge_receipts!(tenant: ctx.site.id, authorize?: false) end
    gone = timed("one site's first night", night)
    assert_in_delta gone, ctx.a_site * 2 / 9, 5
    assert kept(ctx.other) == before
    assert timed("its next night, nothing to remove", night) == 0

    timed("the bars of 30 days", fn -> Control.Receipts.days(ctx.reader, %{}) end)
    lines = Ash.count!(ReceiptCount, tenant: ctx.site.id, authorize?: false)
    IO.puts("#{lines} lines of counts for #{ctx.a_site} receipts")
  end
end
