# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ListsTest do
  @moduledoc """
  Which clients the hub refuses as their person is not on their MCP's list
  (`MishkaAutomation.Hub.Lists`), said for many at once in a fixed number of reads, and which rows a
  change of a client or of a list moves.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.{Lists, Numbers}
  alias MishkaAutomation.Test.Hub

  setup ctx do
    mcp = Hub.hub_mcp!(key: "shop", access: :people, actor: ctx.site_admin, tenant: ctx.site.id)
    [on, off] = for _n <- 1..2, do: staff!(ctx)
    listed = Hub.hub_mcp_person!(mcp, on, actor: ctx.site_admin)
    taken = Hub.hub_mcp_person!(mcp, off, actor: ctx.site_admin)

    keys = %{
      on: hub_key!(ctx, name: "on-it", group: "shop", user_id: on.id),
      off: hub_key!(ctx, name: "off-it", group: "shop", user_id: off.id),
      elsewhere: hub_key!(ctx, name: "elsewhere", group: "read", user_id: off.id),
      master: hub_key!(ctx, name: "a-master", group: "shop", actor: ctx.master)
    }

    Ash.destroy!(taken, action: :remove, actor: ctx.site_admin, tenant: ctx.site.id)
    %{mcp: mcp, listed: listed, taken: taken, keys: keys}
  end

  defp staff!(ctx),
    do:
      create_user_with_permissions!(["admin:dashboard:automation:hub:keys"], site_id: ctx.site.id)

  test "only a live client of a person taken off is refused: not a listed one's, a master's or one elsewhere",
       ctx do
    %{on: on, off: off, elsewhere: elsewhere, master: master} = ctx.keys
    assert Lists.off([on, off, elsewhere, master]) == [false, true, false, false]
    assert Lists.off([%{off | revoked_at: DateTime.utc_now()}]) == [false]

    assert {:ok, %{"shop" => %{keys: 2, people: 2}}} = Numbers.by_group(ctx.site.id, ["shop"])
    assert {:ok, %{"shop" => %{keys: 2}}} = Numbers.by_group(ctx.master, ["shop"])
  end

  test "the same few reads answer one client or many, and none is asked for MCPs in code", ctx do
    %{on: on, off: off, elsewhere: elsewhere, master: master} = ctx.keys

    assert {[true], one} = queries(fn -> Lists.off([off]) end)
    assert {_said, many} = queries(fn -> Lists.off([off, on, master, off, on]) end)
    assert {[_mcps, _people, _masters], [_, _, _]} = {one, many}

    assert {[false], []} = queries(fn -> Lists.off([elsewhere]) end)
  end

  test "a client moves its person's row on the list, and a list moves their clients on that MCP",
       ctx do
    assert Lists.people_of(%{data: ctx.keys.on}) == [ctx.listed.id]
    assert Lists.people_of(%{data: ctx.keys.off}) == []
    assert Lists.people_of(%{data: ctx.keys.elsewhere}) == []
    assert Lists.clients_of(%{data: ctx.taken}) == [ctx.keys.off.id]
  end
end
