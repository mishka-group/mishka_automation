# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.OperationTest do
  @moduledoc """
  A real operation tracked by the core with "Keep agent receipts" on (#81): the core announces
  its receipt, Automation's plugin hands it to the node's writer, and the receipt is saved within
  2 seconds with its stages. Saving adds no query to the operation's own process, whatever the
  writer is doing.

  Not async: the core's receipts switch and the node's writer are the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaCmsCore.Agent.Receipts

  @receipts_table "mishka_automation_receipts"

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    writer = Process.whereis(Writer)
    Ecto.Adapters.SQL.Sandbox.allow(MishkaAutomation.Repo, self(), writer)

    Receipts.switch(true)
    on_exit(fn -> Receipts.switch(false) end)

    ref = :telemetry_test.attach_event_handlers(self(), [Writer.saved_event()])
    %{site: site, admin: admin, writer: writer, ref: ref}
  end

  defp operation(%{site: site, admin: admin}) do
    Receipts.track(
      "automation:project:list",
      [site_id: site.id, actor: admin, source: :agent],
      fn _id ->
        MishkaAutomation.list_projects!(actor: admin, tenant: site.id)
      end
    )
  end

  test "a finished operation is saved within 2 seconds with its stages", ctx do
    {_projects, receipt} = operation(ctx)
    id = receipt.id

    assert_receive {[:mishka_cms, :automation_receipts, :saved], _ref, _count,
                    %{writer: Writer, receipt_ids: [^id]}}

    assert {:ok, row} = MishkaAutomation.get_receipt(id, authorize?: false)
    assert row.site_id == ctx.site.id
    assert row.status == receipt.status
    assert row.source == :agent
    assert Enum.map(row.stages, & &1["kind"]) == Enum.map(receipt.stages, &to_string(&1.kind))
  end

  test "saving adds no query to the operation, even with the writer blocked", ctx do
    {{_projects, first}, saving} = queries(fn -> operation(ctx) end)
    refute @receipts_table in saving
    first_id = first.id

    assert_receive {[:mishka_cms, :automation_receipts, :saved], _ref, _count,
                    %{writer: Writer, receipt_ids: [^first_id]}}

    :ok = :sys.suspend(ctx.writer)
    {{_projects, second}, blocked} = queries(fn -> operation(ctx) end)
    :ok = :sys.resume(ctx.writer)

    assert blocked == saving
    second_id = second.id

    assert_receive {[:mishka_cms, :automation_receipts, :saved], _ref, _count,
                    %{writer: Writer, receipt_ids: [^second_id]}}

    assert {:ok, _row} = MishkaAutomation.get_receipt(second.id, authorize?: false)
  end
end
