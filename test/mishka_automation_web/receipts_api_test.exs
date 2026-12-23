# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ReceiptsApiTest do
  @moduledoc """
  `GET /v1/tenant/admin/mishka-automation/receipt` and `/:id` (#83), through the CMS's own API
  plugs: a script reads what an agent reads, on the site of the address, by the names of the API
  (`admin:api:…`), and is told nothing of a receipt it may not read.
  """
  use MishkaAutomation.ConnCase, async: false

  alias AshAuthentication.Jwt
  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Test.Receipts, as: Fixture

  @root "/api/json/v1/tenant/admin/mishka-automation/receipt"
  @seen "admin:api:runtime:redirect"

  setup do
    site = create_site!()
    other = create_site!()
    held = ["admin:api:agent:receipts", @seen]
    for %{id: id} <- [site, other], do: Fixture.install!(id)

    %{
      site: site,
      other: other,
      reader: create_user_with_permissions!(held, site_id: site.id),
      stranger: create_user_with_permissions!(held, site_id: other.id),
      staff: create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)
    }
  end

  defp ask(user, site, path, params \\ %{}) do
    {:ok, token, _claims} = Jwt.token_for_user(user, %{}, tenant: site.id)

    answer =
      build_conn()
      |> Map.put(:host, site.host)
      |> put_req_header("accept", "application/json")
      |> put_req_header("authorization", "Bearer " <> token)
      |> get(@root <> path, params)

    {answer.status, JSON.decode!(answer.resp_body)}
  end

  test "a script reads one receipt as an agent does, and lists the latest", ctx do
    bad = Fixture.save!(ctx.site.id, visibility: [@seen], failed: true)
    good = Fixture.save!(ctx.site.id, visibility: [@seen])

    assert ask(ctx.reader, ctx.site, "/" <> bad.receipt_id) == {200, Receipts.public(bad)}

    assert {200, %{"receipts" => [%{"id" => newest}, %{"id" => older, "status" => "failed"}]}} =
             ask(ctx.reader, ctx.site, "")

    assert {newest, older} == {good.receipt_id, bad.receipt_id}

    assert {200, %{"receipts" => [%{"stopped_at" => "db_read_back"} = line]}} =
             ask(ctx.reader, ctx.site, "", %{"status" => "failed", "limit" => "5"})

    refute is_map_key(line, "stages")
    assert {400, %{"errors" => [_ | _]}} = ask(ctx.reader, ctx.site, "", %{"limit" => "500"})
  end

  test "another site, a dashboard's names, nobody and no id at all hear the same nothing", ctx do
    saved = Fixture.save!(ctx.site.id, visibility: [@seen])
    unseen = Fixture.save!(ctx.site.id, visibility: ["admin:api:blog:post"])

    for {user, site, id} <- [
          {ctx.reader, ctx.site, "rcpt_nowhere"},
          {ctx.reader, ctx.site, unseen.receipt_id},
          {ctx.stranger, ctx.other, saved.receipt_id},
          {ctx.staff, ctx.site, saved.receipt_id}
        ],
        do: assert({404, %{"errors" => [%{"code" => "not_found"}]}} = ask(user, site, "/" <> id))

    assert {200, %{"receipts" => []}} = ask(ctx.stranger, ctx.other, "")
    assert {200, %{"receipts" => []}} = ask(ctx.staff, ctx.site, "")

    nobody =
      build_conn()
      |> Map.put(:host, ctx.site.host)
      |> put_req_header("accept", "application/json")
      |> get(@root <> "/" <> saved.receipt_id)

    assert nobody.status == 404
  end
end
