# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.RolesTest do
  @moduledoc """
  Who may ask from a chat by the role they have on its server (#50, `MishkaAutomation.Channels.Rules`), who may ask at
  all (`ask`), and for how long the messages are kept: through the real door, against the practice chat that
  plays Discord. There Lena is a moderator and Omar an editor.
  """

  # serve_localhost!/1 caches the master site for the whole node, and a stand-in provider answers.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.BotDesk, only: [answers: 2, bot!: 1, desk: 1, now: 1]
  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{BotItem, ChannelEvent, Run, Scope}
  alias MishkaAutomation.Channels.{Accounts, Rules}
  alias MishkaAutomation.Channels.Practice.World

  @omar %{id: "42", name: "Omar Haddad"}
  @alone %{id: "p42", name: "Omar Haddad", kind: :direct}
  @refused "Only people with a certain role may do this, and only from a channel of the server."

  setup :serve_localhost!
  setup ctx, do: %{admin: create_user_with_permissions!(["*"], site_id: ctx.site.id)}
  setup :automation_site
  setup :desk

  setup ctx do
    chat = connect_chat!(ctx, plays: "discord")
    {:ok, roles} = Accounts.roles(chat.account)
    %{chat: chat, roles: Map.new(roles, &{&1.name, %{"id" => &1.id, "name" => &1.name}})}
  end

  defp rule!(ctx, rules), do: step(ctx.chat, :rule, ctx.admin, rules)

  # The group's room with a bot in it.
  defp bot_lives!(ctx) do
    say(ctx.chat, "/ask Hello", in: group())
    drain()
    [room] = rooms(ctx.chat)
    {:ok, room} = Scope.update(now(room), :arrange, %{bot_id: bot!(ctx).id}, ctx.admin)
    answers(ctx, "Fourteen days.")
    room
  end

  defp items(ctx),
    do:
      BotItem
      |> Ash.Query.sort(id: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)

  defp waits!(ctx) do
    draft = %{
      "meta" => %{"name" => "Orders"},
      "triggers" => [
        %{
          "type" => "chat",
          "settings" => %{
            "channel" => MishkaAutomation.Channels.Rooms.account_key(ctx.chat.account.id)
          }
        }
      ],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => [
        %{
          "id" => "one",
          "group" => "one",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 5}
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp runs(ctx),
    do: Run |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false) |> length()

  defp refusals(ctx),
    do:
      for(%{message: %{"text" => @refused} = said} <- deliveries(ctx.chat), do: said["only_for"])

  test "the roles come by name, without everybody's and the bot's own", ctx do
    assert Map.keys(ctx.roles) == ["Editors", "Moderators"]
  end

  describe "who may ask a bot" do
    test "everybody until a rule says otherwise", ctx do
      assert %{ask: "everyone", roles: []} = Rules.of(ctx.chat.account)
      bot_lives!(ctx)
      say(ctx.chat, "/ask How long does a refund take?", in: group())
      drain()
      assert [%{state: :answered}] = items(ctx)
    end

    test "is whoever has the role, linked or not, and another is told so alone, once an hour",
         ctx do
      bot_lives!(ctx)
      rule!(ctx, %{ask: "role", roles: [ctx.roles["Editors"]]})

      for _twice <- 1..2, do: say(ctx.chat, "/ask How long?", in: group())
      drain()
      assert items(ctx) == []
      assert refusals(ctx) == ["41"]

      assert %{note: "A bot lives here, and who wrote it may not ask it."} =
               ctx.chat |> events() |> List.last()

      say(ctx.chat, "/ask How long?", in: group(), as: @omar)
      drain()
      assert [%{state: :answered, from_id: nil}] = items(ctx)
      assert refusals(ctx) == ["41"]
    end

    test "is nobody by a role that was never picked, is gone from the server, or in a private chat",
         ctx do
      bot_lives!(ctx)
      rule!(ctx, %{ask: "role"})
      say(ctx.chat, "/ask None picked", in: group(), as: @omar)
      drain()
      assert items(ctx) == []

      rule!(ctx, %{roles: [ctx.roles["Editors"]]})
      say(ctx.chat, "/ask Alone", in: @alone, as: @omar)
      drain()
      alone = Enum.find(rooms(ctx.chat), &(&1.kind == :direct))
      {:ok, _lives} = Scope.update(now(alone), :arrange, %{bot_id: bot!(ctx).id}, ctx.admin)
      say(ctx.chat, "/ask Alone again", in: @alone, as: @omar)
      drain()
      assert items(ctx) == []

      :ok = World.given(ctx.chat.token, %{roles: []})
      say(ctx.chat, "/ask Gone", in: group(), as: @omar)
      drain()
      assert items(ctx) == []
    end

    test "is a linked person, or an editor of the site, where the rule says so", ctx do
      bot_lives!(ctx)
      reader = create_user_with_permissions!(["admin:dashboard:automation"], site_id: ctx.site.id)
      link!(ctx.chat, reader, as: @omar)

      for {rule, asked} <- [{"linked", 1}, {"editors", 1}, {"admin", 1}] do
        rule!(ctx, %{ask: rule})
        say(ctx.chat, "/ask By #{rule}", in: group())
        say(ctx.chat, "/ask By #{rule}", in: group(), as: @omar)
        drain()
        assert length(items(ctx)) == asked
      end

      link!(ctx.chat, ctx.admin)
      rule!(ctx, %{ask: "editors"})
      say(ctx.chat, "/ask By an editor", in: group())
      drain()
      assert length(items(ctx)) == 2
    end
  end

  describe "who may start a workflow" do
    test "is whoever has the role, and a room may ask for more", ctx do
      waits!(ctx)
      rule!(ctx, %{work: "role", roles: [ctx.roles["Editors"]]})
      say(ctx.chat, "/ask An order", in: group())
      drain()
      assert runs(ctx) == 0
      assert refusals(ctx) == ["41"]

      say(ctx.chat, "/ask An order", in: group(), as: @omar)
      drain()
      assert runs(ctx) == 1

      # An editor of the site who has the role, and nobody who is only one of the two.
      room = Enum.find(rooms(ctx.chat), &(&1.kind == :group))
      {:ok, _room} = Scope.update(room, :arrange, %{work: "editors"}, ctx.admin)
      link!(ctx.chat, ctx.admin)
      for who <- [person(), @omar], do: say(ctx.chat, "/ask Another", in: group(), as: who)
      drain()
      assert runs(ctx) == 1

      rule!(ctx, %{roles: Map.values(ctx.roles)})
      say(ctx.chat, "/ask Another", in: group())
      drain()
      assert runs(ctx) == 2
    end

    test "is by a role in one room alone", ctx do
      waits!(ctx)
      rule!(ctx, %{work: "everyone", roles: [ctx.roles["Editors"]]})
      say(ctx.chat, "/ask An order", in: group())
      drain()
      assert runs(ctx) == 1

      [room] = rooms(ctx.chat)
      {:ok, _room} = Scope.update(now(room), :arrange, %{work: "role"}, ctx.admin)
      say(ctx.chat, "/ask An order", in: group())
      drain()
      assert runs(ctx) == 1
    end
  end

  describe "the rule" do
    test "is refused where a platform tells nobody's roles, and with what is no role", ctx do
      for plays <- ["practice", "telegram"] do
        chat = connect_chat!(ctx, plays: plays, name: "Another " <> plays)

        for rule <- [%{ask: "role"}, %{work: "role"}],
            do: assert({:error, _why} = Scope.update(chat.account, :rule, rule, ctx.admin))
      end

      for wrong <- [
            %{ask: "some"},
            %{roles: [%{"id" => "", "name" => "x"}]},
            %{roles: [%{"id" => "7"}]},
            %{roles: for(n <- 1..51, do: %{"id" => "#{n}", "name" => "R#{n}"})}
          ],
          do: assert({:error, _why} = Scope.update(ctx.chat.account, :rule, wrong, ctx.admin))
    end

    test "of two people who change two of them at once is kept for both", ctx do
      seen = ctx.chat.account
      assert {:ok, _account} = Scope.update(seen, :rule, %{ask: "linked"}, ctx.admin)
      assert {:ok, _account} = Scope.update(seen, :rule, %{work: "admin"}, ctx.admin)
      assert %{ask: "linked", work: "admin"} = Rules.of(read(ctx.chat).account)
    end

    test "of one site says nothing of another", ctx do
      rule!(ctx, %{ask: "role", roles: [ctx.roles["Editors"]], keep_days: 30})
      other = create_site!()
      stranger = create_user_with_permissions!(["*"], site_id: other.id)
      theirs = connect_chat!(%{site: other, admin: stranger}, plays: "discord")
      assert %{ask: "everyone", roles: []} = Rules.of(theirs.account)
      assert theirs.account.keep_days == 90
      account = read(ctx.chat).account

      for params <- [%{ask: "everyone"}, %{keep_days: 1}],
          do: assert({:error, _refused} = Scope.update(account, :rule, params, stranger))
    end
  end

  test "the roles of a writer go when they ask to be forgotten", ctx do
    say(ctx.chat, "/ask Hello", in: group(), as: @omar)
    drain()
    assert %{from_roles: [role]} = ctx.chat |> events() |> List.last()
    assert role == ctx.roles["Editors"]["id"]
    refute inspect(ChannelEvent.__struct__()) =~ role

    say(ctx.chat, "/forget", in: group(), as: @omar)
    drain()
    assert Enum.all?(events(ctx.chat), &(&1.from_roles == []))
  end

  describe "how long the messages are kept" do
    test "is picked within a year, and by who may change the chats", ctx do
      assert ctx.chat.account.keep_days == 90
      chat = rule!(ctx, %{keep_days: 7})
      assert %{keep_days: 7} = read(chat).account
      assert Rules.of(read(chat).account) == Rules.of(ctx.chat.account)

      for wrong <- [0, 366],
          do:
            assert(
              {:error, _why} = Scope.update(chat.account, :rule, %{keep_days: wrong}, ctx.admin)
            )

      master = create_user_with_permissions!(["*"], site_id: nil)

      assert {:ok, %{keep_days: 365}} =
               Scope.update(chat.account, :rule, %{keep_days: 365}, master)

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:channels"],
          site_id: ctx.site.id
        )

      assert {:error, _refused} = Scope.update(chat.account, :rule, %{keep_days: 1}, reader)
    end
  end
end
