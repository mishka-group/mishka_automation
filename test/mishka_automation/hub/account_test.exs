# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AccountTest do
  @moduledoc """
  The "Agent access" page's work (#176), as the person: their own keys, calls and cards only,
  refusals as sentences, and a broadcast counts only when it is about their own rows.
  """
  # The hub settings refresh the settings cache from its own process.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hub.Account
  alias MishkaAutomation.{HubCall, HubClient, Wait}
  alias MishkaCmsCore.Install.Extensions

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    :ok = open_to_site_users!(site.id)
    member = create_user_with_permissions!([], site_id: site.id)
    other = create_user_with_permissions!([], site_id: site.id)
    %{site: site, member: member, other: other}
  end

  test "makes, rotates and revokes only the person's own keys", ctx do
    assert {:ok, %HubClient{} = key} =
             Account.make(ctx.member, %{"name" => "laptop", "group" => "account", "days" => "30"})

    assert "mhub_" <> _rest = key.__metadata__.token
    theirs = own_hub_key!(actor: ctx.other, tenant: ctx.site.id)

    assert {:ok, rotated} = Account.rotate(ctx.member, key.id)
    assert rotated.__metadata__.token != key.__metadata__.token
    assert {:error, [_sentence]} = Account.rotate(ctx.member, theirs.id)
    assert {:error, [_sentence]} = Account.revoke(ctx.member, theirs.id)
    assert {:error, [_sentence]} = Account.revoke(ctx.member, "not-an-id")
    assert {:ok, %HubClient{revoked_at: %DateTime{}}} = Account.revoke(ctx.member, key.id)

    assert %{keys: [%{id: id}], open: true} = Account.page(ctx.member)
    assert id == key.id
  end

  test "a refusal is sentences, and the site's limits are on the page", ctx do
    assert {:error, [sentence | _]} =
             Account.make(ctx.member, %{"name" => "x", "group" => "all"})

    assert byte_size(sentence) > 0

    assert %{groups: [%{key: "account"}], most_keys: 3, most_days: 90} =
             Account.page(ctx.member)

    :ok = close_to_site_users!(ctx.site.id)
    assert %{open: false, groups: []} = Account.page(ctx.member)
  end

  test "the person answers their own agent's card from the page", ctx do
    mine = card!(ctx, ctx.member)
    theirs = card!(ctx, ctx.other)

    assert %{cards: [%{id: id}]} = Account.page(ctx.member)
    assert id == mine.id
    assert {:error, [_sentence]} = Account.answer(ctx.member, theirs.id, true)
    assert {:ok, %Wait{state: :answered}} = Account.answer(ctx.member, mine.id, false)
    assert %{cards: []} = Account.page(ctx.member)
  end

  test "a broadcast counts only for the person's own rows", ctx do
    mine = %HubClient{user_id: ctx.member.id}
    asks = %Wait{purpose: :hub, asked: ["user:" <> ctx.member.id]}

    assert Account.mine?(%Phoenix.Socket.Broadcast{payload: %{data: mine}}, ctx.member)
    assert Account.mine?(asks, ctx.member)
    refute Account.mine?(%HubCall{user_id: ctx.other.id}, ctx.member)
    refute Account.mine?(%Wait{purpose: :run, asked: ["user:" <> ctx.member.id]}, ctx.member)
    assert length(Account.topics(ctx.member)) == 3
  end

  test "a master acts on the site of the page they opened", ctx do
    master = create_user_with_permissions!(["*"])
    person = Account.in_site(master, ctx.site.id)

    assert person.site_id == ctx.site.id
    assert {:ok, key} = Account.make(person, %{"name" => "mine", "group" => "account"})
    assert key.user_id == master.id
    assert Account.in_site(ctx.member, Ecto.UUID.generate()).site_id == ctx.site.id
  end

  defp card!(ctx, person) do
    people = ["user:" <> person.id]
    until = DateTime.add(DateTime.utc_now(), 1, :hour)

    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: %{"title" => "Agent asks", "answered_by" => people, "options" => []},
        title: "Agent asks",
        asked: people,
        until: until,
        remind_at: until
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end
end
