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

  alias MishkaAutomation.Hub.{Account, Settings}
  alias MishkaAutomation.{HubCall, HubClient, Wait}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings, as: CoreSettings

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
    assert {:error, %{group: [sentence | _]}} =
             Account.make(ctx.member, %{"name" => "x", "group" => "all"})

    assert byte_size(sentence) > 0

    assert %{groups: [%{key: "account"}], most_keys: 3, most_days: 90} =
             Account.page(ctx.member)

    :ok = close_to_site_users!(ctx.site.id)
    assert %{open: false, groups: []} = Account.page(ctx.member)
  end

  describe "a form sent without the browser's checks" do
    test "more days than the site allows is refused with the site's own limit", ctx do
      for days <- ["999", "181", "120", "91"] do
        assert {:error, %{days: sentences} = by_input} = make(ctx, days: days)
        assert Map.keys(by_input) == [:days]

        assert Enum.map(sentences, &unmarked/1) == ["A key here lasts from 1 to 90 days."],
               "days #{days}"
      end

      {:ok, 30} =
        CoreSettings.put(Settings.keys().site_user_days, 30,
          site_id: ctx.site.id,
          category: "automation"
        )

      assert {:error, %{days: sentences}} = make(ctx, days: "45")
      assert Enum.map(sentences, &unmarked/1) == ["A key here lasts from 1 to 30 days."]
      assert Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id) == []
    end

    test "days that are not a whole number of at least 1 are refused, never the site's most",
         ctx do
      for days <- ["0", "-1", "abc", "1.5", "9999999999999999999999"] do
        assert {:error, %{days: sentences} = by_input} = make(ctx, days: days)
        assert Map.keys(by_input) == [:days]

        assert Enum.map(sentences, &unmarked/1) == ["A key here lasts from 1 to 90 days."],
               "days #{days}"
      end

      assert Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id) == []
    end

    test "no days, or empty days, is the site's most", ctx do
      for params <- [%{"name" => "a", "group" => "account"}, %{"name" => "b", "days" => ""}] do
        assert {:ok, key} = Account.make(ctx.member, Map.put_new(params, "group", "account"))
        assert DateTime.diff(key.ends_at, DateTime.utc_now(), :day) in 89..90
      end
    end

    test "an empty or too long name is refused with a sentence about the name", ctx do
      for name <- ["", "   ", String.duplicate("a", 81)] do
        assert {:error, %{name: sentences} = by_input} = make(ctx, name: name)
        assert Map.keys(by_input) == [:name]

        assert Enum.map(sentences, &unmarked/1) == [
                 "Give the key a name of at most 80 characters."
               ]
      end
    end

    test "a missing or closed group is refused with a sentence about the group", ctx do
      for group <- ["", "all", "no-such-group"] do
        assert {:error, %{group: [sentence]} = by_input} = make(ctx, group: group)
        assert Map.keys(by_input) == [:group]
        assert unmarked(sentence) == "This site does not open this group to its users."
      end
    end

    test "every fault at once: one sentence a field, under the input it belongs to", ctx do
      assert {:error, by_input} = make(ctx, name: "", group: "", days: "abc")

      assert Map.new(by_input, fn {input, sentences} ->
               {input, Enum.map(sentences, &unmarked/1)}
             end) ==
               %{
                 days: ["A key here lasts from 1 to 90 days."],
                 name: ["Give the key a name of at most 80 characters."],
                 group: ["This site does not open this group to its users."]
               }
    end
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

  defp make(ctx, fields) do
    params = Map.new(fields, fn {name, value} -> {to_string(name), value} end)
    Account.make(ctx.member, Map.merge(%{"name" => "laptop", "group" => "account"}, params))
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
