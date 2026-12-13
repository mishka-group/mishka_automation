# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OwnKeysTest do
  @moduledoc """
  A site user's own agent keys (#176): off until the site lets its users in, only the groups it
  opens, read only and as the person, as many and as long as the site allows; nobody reads,
  rotates or revokes another person's key, and the person answers only their own agent's cards.
  """
  # Marking Automation installed and the hub settings refresh the settings cache from its process.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hooks.HubLimits
  alias MishkaAutomation.Hub.{Auth, Settings}
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Wait
  alias MishkaCmsCore.Install.Extensions

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    member = create_user_with_permissions!([], site_id: site.id)
    %{site: site, member: member}
  end

  defp own(ctx, opts \\ []),
    do: Ash.create(own_changeset(ctx, opts))

  defp own_changeset(ctx, opts) do
    HubClient
    |> Ash.Changeset.for_create(
      :issue_own,
      Map.new(Keyword.merge([name: "mine", group: "account"], opts)),
      actor: Keyword.get(opts, :actor, ctx.member),
      tenant: ctx.site.id
    )
  end

  defp conn(site, token) do
    Plug.Test.conn(:post, "/mcp/account")
    |> Plug.Conn.assign(:current_site, site)
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
  end

  test "the site's users are kept out until it lets them in", ctx do
    assert Settings.get(ctx.site.id).site_users == false
    assert {:error, %Ash.Error.Invalid{}} = own(ctx)

    :ok = open_to_site_users!(ctx.site.id)
    key = own_hub_key!(actor: ctx.member, tenant: ctx.site.id)

    assert %HubClient{kind: :key, read_only: true, group: "account"} = key
    assert key.user_id == ctx.member.id and key.made_by_id == ctx.member.id
    assert {:ok, caller} = Auth.caller(conn(ctx.site, key.__metadata__.token), "account")
    assert caller.user.id == ctx.member.id and caller.read_only

    :ok = close_to_site_users!(ctx.site.id)
    assert {:error, _refused} = Auth.caller(conn(ctx.site, key.__metadata__.token), "account")
  end

  test "only the groups the site opens, never a staff group", ctx do
    :ok = open_to_site_users!(ctx.site.id, [])
    assert {:error, %Ash.Error.Invalid{errors: [%{field: :group}]}} = own(ctx)

    :ok = open_to_site_users!(ctx.site.id)

    for staff_group <- ["read", "all"],
        do: assert({:error, %Ash.Error.Invalid{}} = own(ctx, group: staff_group))
  end

  test "a key of one's own never changes things, even when the request asks for it", ctx do
    :ok = open_to_site_users!(ctx.site.id)

    case own(ctx, read_only: false) do
      {:ok, key} -> assert key.read_only
      {:error, %Ash.Error.Invalid{}} -> :refused
    end

    assert Enum.all?(Ash.read!(HubClient, authorize?: false, tenant: ctx.site.id), & &1.read_only)
  end

  test "as many keys and as long as the site allows", ctx do
    :ok = open_to_site_users!(ctx.site.id)

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :ends_in_days}]}} =
             own(ctx, ends_in_days: Settings.site_user_days(ctx.site.id) + 1)

    for _key <- 1..Settings.site_user_keys(ctx.site.id),
        do: own_hub_key!(actor: ctx.member, tenant: ctx.site.id)

    assert {:error, %Ash.Error.Invalid{}} = own(ctx)

    [first | _rest] = Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id)

    first
    |> Ash.Changeset.for_update(:revoke, %{why: "lost"}, actor: ctx.member, tenant: ctx.site.id)
    |> Ash.update!()

    assert {:ok, _room_again} = own(ctx)
  end

  test "a person never reads, rotates or revokes another person's key", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    other = create_user_with_permissions!([], site_id: ctx.site.id)
    theirs = own_hub_key!(actor: other, tenant: ctx.site.id)
    mine = own_hub_key!(actor: ctx.member, tenant: ctx.site.id)

    assert [%{id: id}] = Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id)
    assert id == mine.id

    for {action, args} <- [rotate: %{}, revoke: %{why: "x"}] do
      assert {:error, _forbidden} =
               theirs
               |> Ash.Changeset.for_update(action, args, actor: ctx.member, tenant: ctx.site.id)
               |> Ash.update()
    end
  end

  test "a member of another site makes no key here", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    elsewhere = create_site!()
    stranger = create_user_with_permissions!([], site_id: elsewhere.id)

    assert {:error, _refused} = own(ctx, actor: stranger)
  end

  test "the person answers their own agent's card, and no one else's", ctx do
    other = create_user_with_permissions!([], site_id: ctx.site.id)
    mine = card!(ctx, ctx.member)
    theirs = card!(ctx, other)

    assert [%{id: id}] =
             Wait
             |> Ash.Query.for_read(:own_hub_cards, %{}, actor: ctx.member, tenant: ctx.site.id)
             |> Ash.read!()

    assert id == mine.id

    assert {:error, _forbidden} = answer(theirs, ctx.member, ctx.site.id)
    assert {:ok, %Wait{state: :answered}} = answer(mine, ctx.member, ctx.site.id)
  end

  test "the hub's settings are rows of the Limits part, closed by default", ctx do
    rows = SiteLimits.rows(ctx.site.id)
    names = MapSet.new(rows, & &1.name)

    for row <- HubLimits.rows(), do: assert(row.name in names)

    assert %{default: false} = Enum.find(rows, &(&1.key == Settings.keys().site_users))
    assert %{default: true} = Enum.find(rows, &(&1.key == Settings.group_key("account")))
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

  defp answer(card, actor, site_id) do
    card
    |> Ash.Changeset.for_update(:answer, %{answer: %{"answer" => "approved"}},
      actor: actor,
      tenant: site_id
    )
    |> Ash.update()
  end
end
