# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SiteUserKeysTest do
  @moduledoc """
  A site user's agent keys (#176), made only by an admin on the dashboard (owner, 2026-12-13): a
  manager makes one acting as the person, read only; it is made and works only while the site lets
  its users in, and only in the groups it opens. A site user makes no key of their own, nobody reads,
  rotates or revokes another person's key, and the person answers only their own agent's cards.
  An Ask-first card of a site user's agent also asks the site's people who may decide, so it is
  answered even though a site user cannot open Decisions.
  """
  # Marking Automation installed and the hub settings refresh the settings cache from its process.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hooks.HubLimits
  alias MishkaAutomation.Hub.{Auth, Call, Caller, Settings}
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.{Tools, Wait}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @manage "admin:dashboard:automation:hub:manage"

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    member = create_user_with_permissions!([], site_id: site.id)
    manager = create_user_with_permissions!([@manage], site_id: site.id)
    %{site: site, member: member, manager: manager}
  end

  defp for_member(ctx, opts \\ []) do
    HubClient
    |> Ash.Changeset.for_create(
      :issue,
      [name: "for-member", group: "account", user_id: ctx.member.id]
      |> Keyword.merge(Keyword.delete(opts, :actor))
      |> Map.new(),
      actor: Keyword.get(opts, :actor, ctx.manager),
      tenant: ctx.site.id
    )
    |> Ash.create()
  end

  defp conn(site, token) do
    Plug.Test.conn(:post, "/mcp/account")
    |> Plug.Conn.assign(:current_site, site)
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
  end

  test "an admin's key acting as a site user is read only and works while the site lets them in",
       ctx do
    assert Settings.get(ctx.site.id).site_users == false
    assert {:error, %Ash.Error.Invalid{errors: [%{field: :user_id}]}} = for_member(ctx)

    :ok = open_to_site_users!(ctx.site.id)
    assert {:ok, key} = for_member(ctx)

    assert %HubClient{kind: :key, read_only: true, group: "account"} = key
    assert key.user_id == ctx.member.id and key.made_by_id == ctx.manager.id
    assert {:ok, caller} = Auth.caller(conn(ctx.site, key.__metadata__.token), "account")
    assert caller.user.id == ctx.member.id and caller.read_only

    :ok = close_to_site_users!(ctx.site.id)
    assert {:error, _refused} = Auth.caller(conn(ctx.site, key.__metadata__.token), "account")
  end

  test "a key acting as a site user never changes things", ctx do
    assert {:error, %Ash.Error.Invalid{errors: errors}} = for_member(ctx, read_only: false)
    assert Enum.any?(errors, &(Map.get(&1, :field) == :read_only))
  end

  test "a site user makes no key of their own: there is no action and :issue refuses them", ctx do
    refute Ash.Resource.Info.action(HubClient, :issue_own)
    refute Ash.Resource.Info.action(Wait, :own_hub_cards)
    :ok = open_to_site_users!(ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             for_member(ctx, actor: ctx.member, user_id: ctx.member.id)

    assert Ash.read!(HubClient, authorize?: false, tenant: ctx.site.id) == []
  end

  test "a person never reads, rotates or revokes another person's key", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    other = create_user_with_permissions!([], site_id: ctx.site.id)
    {:ok, theirs} = for_member(ctx, user_id: other.id, name: "for-other")
    {:ok, mine} = for_member(ctx)

    assert [%{id: id}] = Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id)
    assert id == mine.id

    for {action, args} <- [rotate: %{}, revoke: %{why: "x"}] do
      assert {:error, _forbidden} =
               theirs
               |> Ash.Changeset.for_update(action, args, actor: ctx.member, tenant: ctx.site.id)
               |> Ash.update()
    end

    assert {:ok, %HubClient{revoked_at: %DateTime{}}} =
             mine
             |> Ash.Changeset.for_update(:revoke, %{why: "lost"},
               actor: ctx.member,
               tenant: ctx.site.id
             )
             |> Ash.update()
  end

  test "the person answers their own agent's card, and no one else's", ctx do
    other = create_user_with_permissions!([], site_id: ctx.site.id)
    mine = card!(ctx, ctx.member)
    theirs = card!(ctx, other)

    assert {:error, _forbidden} = answer(theirs, ctx.member, ctx.site.id)
    assert {:ok, %Wait{state: :answered}} = answer(mine, ctx.member, ctx.site.id)
  end

  test "the hub's settings are rows of the Limits part, closed by default, with no own-key limits",
       ctx do
    rows = SiteLimits.rows(ctx.site.id)
    names = MapSet.new(rows, & &1.name)

    for row <- HubLimits.rows(), do: assert(row.name in names)

    assert %{default: false} = Enum.find(rows, &(&1.key == Settings.keys().site_users))
    assert %{default: true} = Enum.find(rows, &(&1.key == Settings.group_key("account")))
    refute "hub.site_user_keys" in names or "hub.site_user_days" in names
  end

  describe "an Ask-first card of a site user's agent" do
    setup ctx do
      :ok = plug_in(Operation.event(), HubOperations)
      :ok = plug_in("hub:tools", HubTools)
      :ok = open_to_site_users!(ctx.site.id)

      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, _} =
        StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test.my_projects"), :ask)

      decider =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      %{decider: decider}
    end

    defp ask!(ctx, person, group) do
      {:ok, caller} =
        Caller.builder(%{
          user: AccessPermissions.with_permissions(person),
          site_id: ctx.site.id,
          group: group,
          read_only: true
        })

      assert {:asked, %{card: card_id}} = Call.run(caller, "hub_test.my_projects", %{})
      Ash.get!(Wait, card_id, authorize?: false, tenant: ctx.site.id)
    end

    test "the deciders are who may open Decisions" do
      assert Call.deciders() ==
               MishkaAutomationWeb.SidebarMenu.permissions("automation.decisions")
    end

    test "also asks the site's people who may decide, and one of them answers it", ctx do
      card = ask!(ctx, ctx.member, "account")
      deciders = Enum.map(Call.deciders(), &("permission:" <> &1))

      assert card.asked == ["user:" <> ctx.member.id | deciders]
      assert card.decision["answered_by"] == card.asked

      assert [%{id: id}] =
               Ash.read!(Wait,
                 action: :deck_waiting,
                 actor: ctx.decider,
                 tenant: ctx.site.id
               )

      assert id == card.id
      assert {:ok, %Wait{state: :answered}} = answer(card, ctx.decider, ctx.site.id)
    end

    test "a person who opens Decisions is asked alone, as before", ctx do
      card = ask!(ctx, ctx.decider, "account")
      assert card.asked == ["user:" <> ctx.decider.id]
    end

    test "the site user still answers their own agent's card", ctx do
      card = ask!(ctx, ctx.member, "account")
      assert {:ok, %Wait{state: :answered}} = answer(card, ctx.member, ctx.site.id)
    end
  end

  defp card!(ctx, person) do
    people = ["user:" <> person.id]
    until = DateTime.add(DateTime.utc_now(), 1, :hour)

    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: %{
          "title" => "Agent asks",
          "acts_as" => person.id,
          "answered_by" => people,
          "options" => []
        },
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
