# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ReceiptsTest do
  @moduledoc """
  Reading the saved receipts of a page (`MishkaAutomation.Receipts.of/3`, #341): the ones named, by
  id, in one query, as the reader; no query for no id.
  """
  # The site's installed extensions are kept for the node.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Test.Receipts, as: Fixture

  doctest Receipts

  setup :automation_site

  test "the receipts named are read once, as the reader", ctx do
    Fixture.install!(ctx.site.id)
    [one, _other] = for _each <- 1..2, do: Fixture.save!(ctx.site.id)
    site = [site_id: ctx.site.id]

    reader =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:agent:receipts"],
        site
      )

    {found, tables} =
      queries(fn -> Receipts.of([one.receipt_id, nil, one.receipt_id], reader, ctx.site.id) end)

    assert Map.keys(found) == [one.receipt_id]
    assert tables == ["mishka_automation_receipts"]

    assert Receipts.of([one.receipt_id], ctx.admin, ctx.site.id) == %{}
    assert queries(fn -> Receipts.of([nil], reader, ctx.site.id) end) == {%{}, []}
  end
end
