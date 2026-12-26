# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.PeopleTest do
  @moduledoc """
  Who somebody in a chat is for the site (#48, `MishkaAutomation.Channels.People`): the code that
  links them, who may make one, and what the rules of a chat let them start.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{ChannelIdentity, ChannelLinkCode, Run, Scope}
  alias MishkaAutomation.Channels.{People, Rooms, Rules}
  alias MishkaAutomation.Engine.Origin

  @write "admin:dashboard:automation:channels:write"
  @wrong String.duplicate("a", 32)
  @omar %{id: "42", name: "Omar Haddad"}

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    chat = connect_chat!(ctx)
    person = create_user_with_permissions!([], site_id: ctx.site.id, email: "lena@shop.test")
    %{chat: chat, person: person}
  end

  defp code!(ctx, user, by \\ nil) do
    {:ok, row} = make_code(ctx.chat, user, by || ctx.admin)
    row.__metadata__.code
  end

  defp said(ctx, opts \\ []), do: ctx.chat |> lines(opts) |> List.last() |> elem(1)

  defp send!(ctx, text, opts \\ []) do
    say(ctx.chat, text, opts)
    drain()
    said(ctx, opts)
  end

  defp linked(ctx),
    do: Ash.read!(ChannelIdentity, tenant: ctx.site.id, authorize?: false, page: false)

  defp refusal({:error, %{errors: [%{message: message} | _more]}}), do: unmarked(message)

  describe "a code" do
    test "links its person once, and is kept nowhere", ctx do
      code = code!(ctx, ctx.person)
      assert send!(ctx, "/link " <> code) =~ "Your account is linked"
      assert [%{user_id: user_id, external_id: "41", name: "Lena Fischer"}] = linked(ctx)
      assert user_id == ctx.person.id

      event = ctx.chat |> events() |> List.last()
      assert event.text == nil
      assert event.note == "A person linked their account."

      [row] = Ash.read!(ChannelLinkCode, tenant: ctx.site.id, authorize?: false, page: false)
      assert row.used_at
      refute inspect(Map.from_struct(row)) =~ code

      assert send!(ctx, "/link " <> code, as: @omar) == "This code does not work."
      assert [_only_lena] = linked(ctx)
    end

    test "typed in a group is burned, and links nobody", ctx do
      code = code!(ctx, ctx.person)
      assert send!(ctx, "/link " <> code, in: group()) =~ "does not work any more"
      assert linked(ctx) == []
      assert send!(ctx, "/link " <> code) == "This code does not work."
      assert linked(ctx) == []
    end

    test "typed without its command is used in a private chat, and burned in a group", ctx do
      code = code!(ctx, ctx.person)
      assert send!(ctx, "@Shop helper it is " <> code, in: group()) =~ "does not work any more"
      assert (ctx.chat |> events() |> List.last()).text == nil
      assert linked(ctx) == []

      assert send!(ctx, code!(ctx, ctx.person)) =~ "Your account is linked"
      assert [_lena] = linked(ctx)

      say(ctx.chat, "My number is " <> @wrong)
      drain()

      assert %{taken_by: nil, text: "My number is " <> _wrong} =
               ctx.chat |> events() |> List.last()
    end

    test "that ended, or of another account, is a wrong one", ctx do
      ended = code!(ctx, ctx.person)

      ChannelLinkCode
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
      |> Ash.Seed.update!(%{until: DateTime.add(DateTime.utc_now(), -1)}, tenant: ctx.site.id)

      assert send!(ctx, "/link " <> ended) == "This code does not work."

      other = connect_chat!(ctx, name: "Second helper")
      {:ok, row} = make_code(other, ctx.person, ctx.admin)
      assert send!(ctx, "/link " <> row.__metadata__.code) == "This code does not work."
      assert linked(ctx) == []
    end

    test "is tried five times an hour, then not even a right one is taken", ctx do
      for _try <- 1..5, do: assert(send!(ctx, "/link " <> @wrong) == "This code does not work.")
      code = code!(ctx, ctx.person)
      assert send!(ctx, "/link " <> code) =~ "Too many codes"
      assert linked(ctx) == []

      assert send!(ctx, "/link " <> code, as: @omar, in: %{room() | id: "p42"}) =~
               "Your account is linked"
    end

    test "of a later person takes the place of the one before", ctx do
      link!(ctx.chat, ctx.person)
      another = create_user_with_permissions!([], site_id: ctx.site.id)
      link!(ctx.chat, another)
      assert [%{user_id: user_id}] = linked(ctx)
      assert user_id == another.id
    end
  end

  describe "who makes a code" do
    test "everybody for themselves, and a writer only for who may do no more than they", ctx do
      writer = create_user_with_permissions!([@write], site_id: ctx.site.id)

      assert {:ok, _own} = make_code(ctx.chat, ctx.person, ctx.person)
      assert {:ok, _of_less} = make_code(ctx.chat, ctx.person, writer)

      assert ctx.chat |> make_code(ctx.admin, writer) |> refusal() =~ "They may do more"
      assert {:error, %Ash.Error.Forbidden{}} = make_code(ctx.chat, writer, ctx.person)
    end

    test "never a run that acts for a person", ctx do
      acting = Origin.acting(ctx.admin, %{run_id: Ash.UUID.generate()})
      assert ctx.chat |> make_code(ctx.admin, acting) |> refusal() =~ "never a run"
    end

    test "never for a person of another site, nor on an account of one", ctx do
      other = automation_site(%{})
      assert ctx.chat |> make_code(other.admin, ctx.admin) |> refusal() =~ "Pick a person"

      params = %{account_id: ctx.chat.account.id, user_id: other.admin.id}
      made = Scope.create(ChannelLinkCode, :make, params, other.admin, other.site.id)
      assert refusal(made) =~ "not connected"
    end
  end

  test "a linked person is worth what they may do now, and is a guest once they are unlinked",
       ctx do
    link!(ctx.chat, ctx.person)
    %{id: account_id, site_id: site_id} = ctx.chat.account
    assert People.user_id(site_id, account_id, "41", group()) == ctx.person.id
    assert People.user_id(site_id, account_id, "42", group()) == nil

    [identity] = linked(ctx)
    other = automation_site(%{})
    assert {:error, _forbidden} = Scope.destroy(identity, :unlink, other.admin)
    assert :ok = Scope.destroy(identity, :unlink, ctx.person)
    assert People.user_id(site_id, account_id, "41", group()) == nil
  end

  describe "who starts a workflow with a message" do
    setup ctx do
      [room] = rooms(ctx.chat)

      draft = %{
        "meta" => %{"name" => "Orders"},
        "triggers" => [%{"type" => "chat", "settings" => %{"channel" => Rooms.key(room)}}],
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
      %{room: room}
    end

    defp starts(ctx, text) do
      before = runs(ctx)
      say(ctx.chat, text)
      drain()
      runs(ctx) - before
    end

    defp runs(ctx), do: Ash.count!(Run, tenant: ctx.site.id, authorize?: false)

    test "a guest and a linked person who may not change it are refused, an editor starts it",
         ctx do
      assert starts(ctx, "order 1") == 0
      assert said(ctx) =~ "Only people who linked their account"
      lines = length(lines(ctx.chat))
      assert starts(ctx, "order 2") == 0
      assert length(lines(ctx.chat)) == lines + 1, "it is said once an hour"

      link!(ctx.chat, ctx.person)
      assert starts(ctx, "order 3") == 0
      link!(ctx.chat, ctx.admin)
      assert starts(ctx, "order 4") == 1
    end

    test "the account's rule opens it, and the room's own may only be stricter", ctx do
      step(ctx.chat, :rule, ctx.admin, %{work: "everyone"})
      assert starts(ctx, "order 1") == 1

      {:ok, room} = Scope.update(ctx.room, :arrange, %{work: "linked"}, ctx.admin)
      assert starts(ctx, "order 2") == 0

      step(ctx.chat, :rule, ctx.admin, %{work: "admin"})
      {:ok, _room} = Scope.update(room, :arrange, %{work: "everyone"}, ctx.admin)
      assert starts(ctx, "order 3") == 0
    end

    test "a rule is one of the list, and is the site's own", ctx do
      assert {:error, _refused} =
               Scope.update(ctx.chat.account, :rule, %{answer: "everyone"}, ctx.admin)

      other = automation_site(%{})

      assert {:error, _forbidden} =
               Scope.update(ctx.chat.account, :rule, %{work: "everyone"}, other.admin)

      assert %{work: "editors", answer: "linked"} = Rules.of(read(ctx.chat).account)
    end
  end
end
