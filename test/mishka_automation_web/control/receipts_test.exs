# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.ReceiptsTest do
  @moduledoc """
  The receipts' reads of the Control room (#82) and their trace: a page, the counts and a trace
  are each a fixed number of queries whatever the receipts; two pages of the log merge the runs'
  lines and the receipts by time and never skip a row; a stage with no time gets no bar.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomationWeb.Control.{Receipts, ReceiptTrace}

  @table "mishka_automation_receipts"

  setup do
    site = create_site!()
    Fixture.install!(site.id)

    reader =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:agent:receipts"],
        site_id: site.id
      )

    %{site: site, reader: reader}
  end

  defp seed!(site, count) do
    for index <- 1..count do
      Fixture.save!(site.id,
        operation: "test:op_#{rem(index, 3)}",
        finished_at: DateTime.add(DateTime.utc_now(), -index, :second)
      )
    end
  end

  defp read_count(fun) do
    {result, tables} = queries(fun)
    {result, Enum.count(tables, &(&1 == @table))}
  end

  test "a page is one query, the counts two and a trace one, for 3 receipts or 30", ctx do
    args = %{since: DateTime.add(DateTime.utc_now(), -3600, :second), level: "debug"}

    for count <- [3, 27] do
      [first | _rows] = seed!(ctx.site, count)

      assert {{_rows, _more?, _keyset}, 1} =
               read_count(fn -> Receipts.page(ctx.reader, args, nil, 40) end)

      assert {%{operations: operations}, 2} =
               read_count(fn -> Receipts.counts(ctx.reader, args) end)

      assert [_, _, _] = operations

      assert {{:ok, _receipt}, 1} =
               read_count(fn -> Receipts.trace(ctx.reader, first.receipt_id) end)
    end
  end

  test "a filter of a run reads no receipt and runs no query", ctx do
    seed!(ctx.site, 2)
    args = %{run_id: Ecto.UUID.generate()}

    assert {{[], false, nil}, 0} = read_count(fn -> Receipts.page(ctx.reader, args, nil, 40) end)
    assert {%{receipt: 0}, 0} = read_count(fn -> Receipts.counts(ctx.reader, args) end)
  end

  test "two pages of the log merge both kinds by time and never skip a row" do
    at = fn seconds -> DateTime.add(~U[2026-12-10 10:00:00Z], -seconds, :second) end

    line = fn seconds ->
      %{at: at.(seconds), seq: seconds, __metadata__: %{keyset: "l#{seconds}"}}
    end

    receipt = fn seconds ->
      %{finished_at: at.(seconds), id: seconds, __metadata__: %{keyset: "r#{seconds}"}}
    end

    lines = {Enum.map([1, 4, 5], line), true, nil}
    receipts = {Enum.map([2, 3, 6], receipt), false, nil}

    {shown, run_after, receipt_after, more?} = Receipts.merge(lines, receipts, {nil, nil}, 4)

    assert Enum.map(shown, &Map.get(&1, :seq, &1[:id])) == [1, 2, 3, 4]
    assert {run_after, receipt_after, more?} == {"l4", "r3", true}

    {shown, run_after, receipt_after, _more?} =
      Receipts.merge(
        {[line.(5)], false, nil},
        {[receipt.(6)], false, nil},
        {run_after, receipt_after},
        4
      )

    assert Enum.map(shown, &Map.get(&1, :seq, &1[:id])) == [5, 6]
    assert {run_after, receipt_after} == {"l5", "r6"}
  end

  test "a line's Done by names a person as a run's line does, and a word said twice only once",
       ctx do
    row = Fixture.save!(ctx.site.id, source: :agent)
    who = &ReceiptTrace.line(&1, "Etc/UTC").who

    assert row.actor_kind == :user
    assert unmarked(who.(row)) == "A person · Agent"
    assert {"Who", "A person"} in ReceiptTrace.build(row, "Etc/UTC").chips
    assert unmarked(who.(%{row | actor_kind: :master, source: :admin})) == "A person · Admin page"
    assert unmarked(who.(%{row | actor_kind: :system})) == "Agent"
    assert unmarked(who.(%{row | actor_kind: :system, source: :system})) == "System"
    assert unmarked(who.(%{row | actor_kind: :system, source: :job})) == "System · Job"
  end

  test "a stage the core gave no time gets no bar; with times, each is placed by its own", ctx do
    row = Fixture.save!(ctx.site.id, ui: :pending)
    trace = ReceiptTrace.build(row, "Etc/UTC")
    rows = Enum.flat_map(trace.groups, & &1.rows)

    assert Enum.map(trace.groups, & &1.label) == ["App", "Database", "Screen"]

    timed = Enum.count(row.stages, &(&1["at"] != nil))
    assert timed >= 2
    assert trace.timed?
    assert Enum.count(rows, & &1.bar) == timed

    untimed = %{row | stages: Enum.map(row.stages, &Map.delete(&1, "at"))}
    trace = ReceiptTrace.build(untimed, "Etc/UTC")
    refute trace.timed?
    assert Enum.all?(Enum.flat_map(trace.groups, & &1.rows), &is_nil(&1.bar))
  end
end
