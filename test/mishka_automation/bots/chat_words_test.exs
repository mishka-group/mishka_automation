# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.ChatWordsTest do
  @moduledoc """
  What a talk in a chat says beside its answers (#22), through the real door, engine and queue against the practice
  chat: the first words of a bot, a person who is asked for and gives the talk back, and what a wake is told of
  before.
  """

  # serve_localhost!/1 caches the master site for the whole node, and a stand-in provider answers.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.BotDesk,
    only: [answers: 2, bot!: 1, desk: 1, notices: 1, now: 1, told: 0]

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{BotItem, BotTalk, ChannelEvent, Run, Scope}
  alias MishkaAutomation.Channels.Practice.World

  @noah %{id: "77", name: "Noah Weber"}

  setup :serve_localhost!
  setup ctx, do: %{admin: create_user_with_permissions!(["*"], site_id: ctx.site.id)}
  setup :automation_site
  setup :desk

  setup ctx do
    chat = connect_chat!(ctx)
    say(chat, "@Shop helper hello", in: group())
    drain()
    bot = bot!(ctx)
    for room <- rooms(chat), do: {:ok, _room} = arrange(room, %{bot_id: bot.id}, ctx.admin)
    %{chat: chat, bot: bot, before: length(lines(chat))}
  end

  defp arrange(room, params, by), do: Scope.update(now(room), :arrange, params, by)

  defp items(ctx),
    do:
      BotItem
      |> Ash.Query.sort(id: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)

  defp talks(ctx), do: Ash.read!(BotTalk, tenant: ctx.site.id, authorize?: false, page: false)

  defp texts(ctx, opts \\ []) do
    for {"Shop helper", text} <- lines(ctx.chat, opts), do: unmarked(text)
  end

  defp asks(ctx, text, opts \\ []) do
    say(ctx.chat, text, opts)
    drain()
  end

  describe "the first words of a bot" do
    test "say that an AI answers, how to reach a person and how to be forgotten, once", ctx do
      answers(ctx, "Fourteen days.")
      asks(ctx, "How long does a refund take?")
      answers(ctx, "Yes.")
      asks(ctx, "For shoes too?")

      assert [first, "Yes."] = texts(ctx)
      assert first =~ "I am a bot: an AI writes my answers."
      assert first =~ ~s("Talk to a person")
      assert first =~ ~s("Forget me")
      assert first =~ "up to 90 days"
      assert String.ends_with?(first, "\n\nFourteen days.")
      # The mailbox shows the answer alone.
      assert [%{answer: "Fourteen days.", introduced: true}, %{introduced: false}] = items(ctx)
    end

    test "name the days the chat is kept", ctx do
      for {days, where} <- [{14, []}, {365, [in: group(), as: @noah]}] do
        step(ctx.chat, :rule, ctx.admin, %{keep_days: days})
        answers(ctx, "Yes.")
        asks(ctx, "@Shop helper Is it open?", where)
        assert ctx |> texts(where) |> List.last() =~ "up to #{days} days"
      end
    end

    test "are not said by a person, and come with the bot's first own answer", ctx do
      [private | _others] = rooms(ctx.chat)
      {:ok, _room} = arrange(private, %{reply: "ask"}, ctx.admin)
      answers(ctx, "Fourteen days.")
      asks(ctx, "How long does a refund take?")
      assert texts(ctx) == []
      [%{state: :draft} = item] = items(ctx)
      {:ok, _item} = Scope.update(item, :send, %{}, ctx.admin)
      drain()
      assert ["I am a bot" <> _rest] = texts(ctx)
    end
  end

  describe "what is older than the chat is kept" do
    defp days_ago!(items, days) do
      MishkaAutomation.Repo.query!(
        "UPDATE mishka_automation_bot_items SET inserted_at = now() - make_interval(days => $2) WHERE id = ANY($1)",
        [Enum.map(items, &Ecto.UUID.dump!(&1.id)), days]
      )
    end

    defp trim!(site) do
      ChannelEvent
      |> Ash.ActionInput.for_action(:trim, %{}, tenant: site.id, authorize?: false)
      |> Ash.run_action!()
    end

    test "is emptied at night with what its wake held, and a newer or an open one stays", ctx do
      answers(ctx, "Fourteen days.")
      for text <- ["An old secret", "A new one"], do: asks(ctx, text)
      [old, new] = items(ctx)
      [private | _group] = rooms(ctx.chat)
      {:ok, _room} = arrange(private, %{reply: "ask"}, ctx.admin)
      answers(ctx, "Fourteen days.")
      asks(ctx, "An open one")
      open = ctx |> items() |> List.last()
      days_ago!([old, open], 15)

      trim!(ctx.site)
      assert %{text: "An old secret", forgotten_at: nil} = now(old)

      step(ctx.chat, :rule, ctx.admin, %{keep_days: 14})
      trim!(ctx.site)
      assert %{answer: nil, forgotten_at: %DateTime{}} = emptied = now(old)
      assert emptied.text == "This is older than its chat is kept."
      run = Ash.get!(Run, old.run_id, tenant: ctx.site.id, authorize?: false)
      refute inspect(run.input) =~ "An old secret"
      assert %{text: "A new one", forgotten_at: nil} = now(new)
      assert %{text: "An open one", state: :draft} = now(open)
    end

    test "stays on another account and another site", ctx do
      answers(ctx, "Fourteen days.")
      asks(ctx, "Mine")
      days_ago!(items(ctx), 15)
      other = create_site!()
      admin = create_user_with_permissions!(["*"], site_id: other.id)

      for owner <- [ctx, %{site: other, admin: admin}] do
        chat = connect_chat!(owner, name: "Another")
        step(chat, :rule, owner.admin, %{keep_days: 1})
        trim!(owner.site)
      end

      assert [%{text: "Mine", forgotten_at: nil}] = items(ctx)
    end
  end

  describe "talk to a person" do
    test "silences the bot for whoever asked, tells where they wait, and gives the talk back",
         ctx do
      asks(ctx, "/person")

      assert [%{state: :person, text: "Asks to talk to a person."} = item] = items(ctx)
      assert ["A person takes over." <> _rest] = texts(ctx)

      assert [%{title: "Somebody asks for a person", body: body}] = notices(ctx.admin)
      assert unmarked(body) =~ "They wait in Lena Fischer · Shop helper"

      # The next message wakes nobody, and is answered by the person.
      asks(ctx, "It is about order 12.")
      assert told() == ""
      [_asked, %{state: :person} = next] = items(ctx)
      {:ok, _item} = Scope.update(next, :answer, %{answer: "I look at it now."}, ctx.admin)
      drain()
      assert List.last(texts(ctx)) == "I look at it now."

      {:ok, _item} = Scope.update(now(item), :close, %{tell: false}, ctx.admin)
      [talk] = talks(ctx)
      :ok = Ash.destroy!(talk, actor: ctx.admin, tenant: ctx.site.id)
      answers(ctx, "Fourteen days.")
      asks(ctx, "How long does a refund take?")
      assert ctx |> texts() |> List.last() |> String.ends_with?("Fourteen days.")
    end

    test "is asked for in words too, and others in the room are still answered", ctx do
      asks(ctx, "@Shop helper Talk to a person.", in: group())
      assert [%{state: :person}] = items(ctx)

      answers(ctx, "Fourteen days.")
      asks(ctx, "@Shop helper How long does a refund take?", in: group(), as: @noah)
      assert ctx |> texts(in: group()) |> List.last() |> String.ends_with?("Fourteen days.")
    end

    test "is asked for once, however often the chat tells it and they say it", ctx do
      asks(ctx, "/person")
      World.again(ctx.chat.token)
      drain()
      assert [_one] = items(ctx)
      assert [_told] = notices(ctx.admin)
      asks(ctx, "/person")
      assert [_first, %{state: :person}] = items(ctx)
      assert length(talks(ctx)) == 1
      assert length(notices(ctx.admin)) == 2
    end

    test "is nobody's where no bot lives, or where no answer goes out", ctx do
      for room <- rooms(ctx.chat), do: arrange(room, %{reply: "never"}, ctx.admin)
      asks(ctx, "/person")

      assert %{taken_by: "bot", note: "No answer goes out" <> _why} =
               ctx.chat |> events() |> List.last()

      for room <- rooms(ctx.chat), do: arrange(room, %{bot_id: nil}, ctx.admin)
      asks(ctx, "/person")
      assert %{taken_by: nil} = ctx.chat |> events() |> List.last()
      assert items(ctx) == []
    end
  end

  describe "what a wake is told of before" do
    test "is what they and the bot said in this talk, and nothing of anybody else", ctx do
      answers(ctx, "Fourteen days.")
      asks(ctx, "@Shop helper How long does a refund take?", in: group())
      answers(ctx, "We open at nine.")
      asks(ctx, "@Shop helper When do you open?", in: group(), as: @noah)
      _before = told()

      answers(ctx, "Yes.")
      asks(ctx, "@Shop helper And for shoes?", in: group())
      sent = told()
      assert sent =~ "They wrote: How long does a refund take?"
      assert sent =~ "You answered: Fourteen days."
      refute sent =~ "When do you open?"
      refute sent =~ "We open at nine."
    end
  end
end
