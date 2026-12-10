# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.ReadingTest do
  @moduledoc """
  Who reads a saved receipt (#81): the core's three tests. A reader without
  `admin:<surface>:agent:receipts`, without the receipt's site, or without the operation's
  visibility name gets "not found", the same as for an id that does not exist; a full admin of
  the surface and a master read it. The filters of `:recent` narrow and never widen.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Test.Receipts, as: Fixture

  @receipts "admin:dashboard:agent:receipts"
  @area "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    other = create_site!()
    Fixture.install!(site.id)

    name = :"receipts_reading_#{System.unique_integer([:positive])}"
    pid = start_supervised!({Writer, name: name, flush_ms: 60_000})
    Ecto.Adapters.SQL.Sandbox.allow(MishkaAutomation.Repo, self(), pid)

    verified = Fixture.public(site.id)
    failed = Fixture.public(site.id, failed: true, source: :admin)

    hidden =
      Fixture.public(site.id,
        operation: "blog:tag:create",
        visibility: ["admin:dashboard:automation:run"]
      )

    nobody = Fixture.public(site.id, operation: "core:undeclared", visibility: [])

    for public <- [verified, failed, hidden, nobody], do: :ok = Writer.hand_over(public, name)
    assert %{saved: 4} = Writer.flush(name)

    %{
      site: site,
      other: other,
      verified: verified,
      failed: failed,
      hidden: hidden,
      nobody: nobody
    }
  end

  defp not_found?(result) do
    match?({:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{} | _]}}, result)
  end

  defp get(id, actor, tenant), do: MishkaAutomation.get_receipt(id, actor: actor, tenant: tenant)

  test "a reader with the permission, the site and the area reads it", ctx do
    reader = create_user_with_permissions!([@receipts, @area], site_id: ctx.site.id)

    assert {:ok, row} = get(ctx.verified["id"], reader, ctx.site.id)
    assert row.receipt_id == ctx.verified["id"]
    assert {:ok, _row} = get(ctx.verified["id"], reader, nil)
  end

  test "a wildcard of the area reads it, a name of the other surface does not", ctx do
    wildcard =
      create_user_with_permissions!([@receipts, "admin:dashboard:automation:*"],
        site_id: ctx.site.id
      )

    assert {:ok, _row} = get(ctx.verified["id"], wildcard, ctx.site.id)
    assert {:ok, _row} = get(ctx.hidden["id"], wildcard, ctx.site.id)
    assert not_found?(get(ctx.nobody["id"], wildcard, ctx.site.id))

    api =
      create_user_with_permissions!([@receipts, "admin:api:automation:workflow"],
        site_id: ctx.site.id
      )

    assert not_found?(get(ctx.verified["id"], api, ctx.site.id))
  end

  test "every refused reader gets not found, the same as an id that does not exist", ctx do
    missing =
      get(
        "rcpt_doesnotexist",
        create_user_with_permissions!([@receipts, @area], site_id: ctx.site.id),
        ctx.site.id
      )

    assert not_found?(missing)

    no_permission = create_user_with_permissions!([@area], site_id: ctx.site.id)
    other_site = create_user_with_permissions!([@receipts, @area], site_id: ctx.other.id)
    no_area = create_user_with_permissions!([@receipts], site_id: ctx.site.id)

    for {reader, tenant} <- [
          {no_permission, ctx.site.id},
          {other_site, ctx.other.id},
          {other_site, nil},
          {no_area, ctx.site.id},
          {nil, ctx.site.id}
        ] do
      assert not_found?(get(ctx.verified["id"], reader, tenant)),
             "#{inspect(reader && reader.id)} read a receipt it may not"
    end

    reader = create_user_with_permissions!([@receipts, @area], site_id: ctx.site.id)
    assert not_found?(get(ctx.hidden["id"], reader, ctx.site.id))
    assert not_found?(get(ctx.nobody["id"], reader, ctx.site.id))
  end

  test "a full admin of the site reads every receipt of it, a master every site's", ctx do
    full = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
    master = create_user_with_permissions!(["admin:dashboard:*"])
    ids = Enum.map([ctx.verified, ctx.failed, ctx.hidden, ctx.nobody], & &1["id"])

    for id <- ids do
      assert {:ok, _row} = get(id, full, ctx.site.id)
      assert {:ok, _row} = get(id, master, nil)
    end

    found = MishkaAutomation.master_recent_receipts!(actor: master)
    assert MapSet.subset?(MapSet.new(ids), MapSet.new(found, & &1.receipt_id))
  end

  test "the filters of recent narrow what the reader reads, newest first", ctx do
    reader = create_user_with_permissions!([@receipts, @area], site_id: ctx.site.id)
    opts = [actor: reader, tenant: ctx.site.id]

    every = MishkaAutomation.recent_receipts!(opts)

    assert MapSet.new(every, & &1.receipt_id) ==
             MapSet.new([ctx.verified["id"], ctx.failed["id"]])

    assert [failed] = MishkaAutomation.recent_receipts!(%{status: :failed}, opts)
    assert failed.receipt_id == ctx.failed["id"]
    assert [%{source: :admin}] = MishkaAutomation.recent_receipts!(%{source: :admin}, opts)
    assert [] = MishkaAutomation.recent_receipts!(%{operation: "blog:tag:create"}, opts)
    assert [_one] = MishkaAutomation.recent_receipts!(%{limit: 1}, opts)

    later = DateTime.add(DateTime.utc_now(), 60, :second)
    assert [] = MishkaAutomation.recent_receipts!(%{from: later}, opts)
  end

  test "a site's admin reads no receipt of another site, and the API surface asks its own name",
       ctx do
    other_admin = create_user_with_permissions!([@receipts, @area], site_id: ctx.other.id)
    assert [] = MishkaAutomation.recent_receipts!(actor: other_admin, tenant: ctx.other.id)

    dashboard_only = create_user_with_permissions!([@receipts, @area], site_id: ctx.site.id)

    assert not_found?(
             MishkaAutomation.get_receipt(ctx.verified["id"],
               actor: dashboard_only,
               tenant: ctx.site.id,
               context: %{shared: %{admin_surface: :api}}
             )
           )
  end
end
