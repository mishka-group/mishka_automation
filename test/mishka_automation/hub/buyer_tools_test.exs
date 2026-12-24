# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.BuyerToolsTest do
  @moduledoc """
  A buyer's key on the MCP hub (#180), made by an admin acting as the buyer, with a test shop's tools
  (`MishkaAutomation.Test.Hooks.HubShopTools`): the `account` group hands a buyer only reads, so
  they see their own purchases, files and licences, never another buyer's nor another site's,
  and are never handed a tool that changes anything, a refund among them, though the refund's own
  policy would let them.
  """
  # The hub's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Test.Hooks.HubShopTools

  import MishkaAutomation.Test.Hub, only: [hub_key!: 1, open_to_site_users!: 1]

  alias MishkaAutomation.Hub.{Auth, Catalog}
  alias MishkaAutomation.Test.HubShop.Purchase

  setup do
    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubShopTools)
    people = people!([])

    buyer = create_user_with_permissions!([], site_id: people.site.id)
    other_buyer = create_user_with_permissions!([], site_id: people.site.id)

    Map.merge(people, %{
      buyer: buyer,
      mine: purchase!(people.site.id, buyer),
      theirs: purchase!(people.site.id, other_buyer),
      away: purchase!(people.other.id, people.stranger)
    })
  end

  defp purchase!(site_id, buyer) do
    unique = System.unique_integer([:positive])

    Purchase
    |> Ash.Generator.changeset_generator(:seed,
      overrides: %{
        site_id: site_id,
        buyer_id: buyer.id,
        item: "Starter kit #{unique}",
        download: "kit-#{unique}.zip",
        licence: "LIC-#{unique}"
      },
      tenant: site_id,
      authorize?: false
    )
    |> Ash.Generator.generate()
  end

  defp key(user, site_id, opts \\ []),
    do: caller(user, site_id, Keyword.merge([group: "account", read_only: false], opts))

  test "a buyer sees their own purchases, files and licences, and no one else's", ctx do
    answer =
      ctx.buyer |> key(ctx.site.id) |> call_tool("hub_shop.my_purchases") |> assert_allowed()

    assert record_ids(answer) == [ctx.mine.id]
    assert [%{"download" => download, "licence" => licence}] = answer["records"]
    assert {download, licence} == {ctx.mine.download, ctx.mine.licence}

    answer =
      ctx.stranger |> key(ctx.other.id) |> call_tool("hub_shop.my_purchases") |> assert_allowed()

    assert record_ids(answer) == [ctx.away.id]
  end

  test "a buyer's key is never handed a tool that changes anything, though its policy allows it",
       ctx do
    names = ctx.buyer |> key(ctx.site.id) |> Catalog.for("account") |> Enum.map(& &1.name)

    assert "hub_shop.my_purchases" in names
    refute "hub_shop.refund" in names

    assert :not_found =
             ctx.buyer
             |> key(ctx.site.id)
             |> call_tool("hub_shop.refund", %{"id" => ctx.mine.id})
             |> assert_denied()

    refute Ash.get!(Purchase, ctx.mine.id, tenant: ctx.site.id, authorize?: false).refunded
  end

  test "a buyer reaches no staff group, and a buyer of another site nothing here", ctx do
    for group <- ~w(all read content dev),
        do: assert(ctx.buyer |> key(ctx.site.id, group: group) |> Catalog.for(group) == [])

    ctx.stranger
    |> key(ctx.site.id)
    |> call_tool("hub_shop.my_purchases")
    |> assert_denied()
  end

  test "an admin's key acting as the buyer reaches the buyer's own tools through the key's door",
       ctx do
    manager =
      create_user_with_permissions!(["admin:dashboard:automation:hub:manage"],
        site_id: ctx.site.id
      )

    :ok = open_to_site_users!(ctx.site.id)

    key =
      hub_key!(
        name: "buyer-agent",
        group: "account",
        user_id: ctx.buyer.id,
        actor: manager,
        tenant: ctx.site.id
      )

    assert key.read_only and key.user_id == ctx.buyer.id

    conn =
      Plug.Test.conn(:post, "/mcp/account")
      |> Plug.Conn.assign(:current_site, ctx.site)
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> key.__metadata__.token)

    assert {:ok, caller} = Auth.caller(conn, "account")
    answer = caller |> call_tool("hub_shop.my_purchases") |> assert_allowed()

    assert record_ids(answer) == [ctx.mine.id]
    caller |> call_tool("hub_shop.refund", %{"id" => ctx.mine.id}) |> assert_denied()
  end

  test "staff and a master on this key see only their own purchases in account", ctx do
    for user <- [ctx.admin, ctx.master] do
      answer = user |> key(ctx.site.id) |> call_tool("hub_shop.my_purchases") |> assert_allowed()
      assert record_ids(answer) == []
    end
  end
end
