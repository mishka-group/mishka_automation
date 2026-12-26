# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.MailTest do
  @moduledoc """
  The mailbox (#58, `MishkaAutomation.Bots.Mail`), as the people and the jobs that use it: the same reason twice
  is one wake; a cap of a chat answers one fixed sentence without a model call; a talk a person took
  waits for them until it is given back or a day passed; and what a person does with an item, a bot at
  work or not. A real race of two takers is `MishkaAutomation.Bots.MailRaceTest`'s.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk

  require Ash.Query

  alias MishkaAutomation.{BotItem, BotTalk, Repo, Run, Scope}
  alias MishkaAutomation.Bots.{Mail, Wakes}

  @bots "admin:dashboard:automation:bots:write"
  @knowledge "admin:dashboard:automation:knowledge"

  setup :site
  setup :automation_site
  setup :desk

  defp act!(item, action, params, person) do
    {:ok, item} = Scope.update(now(item), action, params, person)
    item
  end

  defp talks(bot),
    do:
      BotTalk
      |> Ash.Query.filter(bot_id == ^bot.id)
      |> Ash.read!(tenant: bot.site_id, authorize?: false)

  describe "the same reason twice" do
    test "is one wake, that says how often and holds the latest words", ctx do
      bot = bot!(ctx)
      from = %{wake_key: "order:12", guest: nil, guest_name: nil, room: nil, talk: nil}
      first = hear!(bot, Map.put(from, :text, "Order 12 is late."))
      again = hear!(bot, Map.put(from, :text, "Order 12 is two days late."))
      other = hear!(bot, %{from | wake_key: "order:13"})

      assert again.id == first.id
      assert other.id != first.id
      for text <- ["One.", "Two."], do: answers(ctx, text)
      drain()

      assert %{times: 2, state: :answered} = now(first)
      assert %{times: 1, state: :answered} = now(other)
      runs = Run |> Ash.Query.for_read(:read_any) |> Ash.read!(opts(ctx))
      assert length(runs) == 2
      asked = for _ <- 1..2, do: assert_received({:ai_stand_in, _port, %{body: _body}})
      told = inspect(asked, limit: :infinity, printable_limit: :infinity)
      assert told =~ "told 2 times"
      assert told =~ "Order 12 is two days late."
      refute told =~ "Order 12 is late."
    end

    test "is a new wake once the bot took the first", ctx do
      bot = bot!(ctx, %{at_once: 2})
      from = %{wake_key: "order:12", guest: nil, room: nil, talk: nil}
      first = hear!(bot, from)
      assert {:ok, %{state: :taken}} = Wakes.begin(first)
      assert hear!(bot, from).id != first.id
    end
  end

  describe "a cap of a chat" do
    # What the model was asked, and nothing more: an answer of a cap asks it nothing.
    defp asked, do: receive(do: ({:ai_stand_in, _, _} -> 1 + asked()), after: (0 -> 0))

    test "for one guest answers a fixed sentence, once a day, and asks no model", ctx do
      bot = bot!(ctx, %{guest_a_day: 1, at_once: 5})
      answers(ctx, "Fourteen days.")
      first = hear!(bot)
      drain()
      assert {:say, "Fourteen days."} = first |> now() |> Mail.reply()
      assert asked() == 1

      [second, third] = for _ <- 1..2, do: hear!(bot)
      drain()
      assert %{state: :failed, limit: :guest, run_id: nil} = now(second)
      assert {:say, sentence} = second |> now() |> Mail.reply()
      assert sentence == Mail.limit_said(:guest)
      assert :silent = third |> now() |> Mail.reply()
      assert asked() == 0
      assert_received {[:mishka_cms, :automation_bot, :capped], _ref, _count, %{why: :guest}}

      # Another guest is answered as before.
      answers(ctx, "Fourteen days.")
      other = hear!(bot, %{guest: "chat:43", talk: "chat:8"})
      drain()
      assert %{state: :answered} = now(other)
    end

    test "for a room counts everybody in it", ctx do
      bot = bot!(ctx, %{room_a_day: 1, at_once: 5})
      answers(ctx, "Fourteen days.")
      hear!(bot)
      drain()
      over = hear!(bot, %{guest: "chat:43"})
      drain()
      assert %{limit: :room, run_id: nil} = now(over)
      assert {:say, sentence} = over |> now() |> Mail.reply()
      assert sentence == Mail.limit_said(:room)
    end

    test "of the day and of runs at once end a chat's item, and no person's", ctx do
      bot = bot!(ctx, %{at_once: 1, wakes_a_day: 2})
      assert {:ok, %{state: :taken}} = bot |> hear!() |> Wakes.begin()

      assert {:ok, %{state: :failed, limit: :busy}} =
               bot |> hear!(%{guest: "chat:43", talk: "chat:8"}) |> Wakes.begin()

      # A person of the site waits for their turn instead.
      assert {:ok, %{state: :taken}} = bot |> say!(ctx.admin) |> Wakes.begin()

      assert {:ok, %{state: :failed, limit: :day}} =
               bot |> hear!(%{guest: "chat:44", talk: "chat:9"}) |> Wakes.begin()

      assert {:ok, %{state: :waiting, put_off_by: :wakes}} =
               bot |> say!(ctx.admin) |> Wakes.begin()
    end
  end

  test "a guest's wake reads nothing no visitor may read, and says who asks", ctx do
    bot = bot!(ctx)
    searches(ctx)
    answers(ctx, "I do not know that.")
    item = hear!(bot)
    drain()

    assert %{state: :answered, sources: []} = now(item)
    assert unmarked(run(item).reason) == "Mona, a guest asked it a question"
    assert_received {:ai_stand_in, _port, %{body: _first}}
    assert_received {:ai_stand_in, _port, %{body: second}}
    told = inspect(second, limit: :infinity, printable_limit: :infinity)
    refute told =~ "from the day the desk hears of them"
    assert told =~ "no visitor of the site may read"
  end

  test "a person who lost the right to the notes is read none by the wake they asked for", ctx do
    person = person!(ctx, [@bots, @knowledge])
    item = ctx |> bot!() |> say!(person)
    Repo.query!("DELETE FROM user_permissions WHERE user_id = $1", [Ecto.UUID.dump!(person.id)])
    searches(ctx)
    answers(ctx, "I do not know that.")
    drain()

    assert %{state: :answered, sources: []} = now(item)
  end

  describe "a person in its place" do
    test "answers, stops the wake that goes for it, and the bot is silent until it is given back",
         ctx do
      bot = bot!(ctx)
      item = hear!(bot)
      assert {:ok, %{state: :taken, run_id: run_id}} = Wakes.begin(item)

      act!(item, :answer, %{answer: "I look into it myself."}, ctx.admin)
      drain()

      assert %{state: :answered, answered_by_id: by} = now(item)
      assert by == ctx.admin.id
      assert {:say, "I look into it myself."} = item |> now() |> Mail.reply()
      assert Ash.get!(Run, run_id, action: :read_any, authorize?: false).state == :cancelled

      # The next message waits for the person, who is told; other talks go on.
      waits = hear!(bot, %{text: "Any news?"})
      assert %{state: :person} = waits
      assert "automation:bot:person" in Enum.map(notices(ctx.admin), & &1.type)
      answers(ctx, "Fourteen days.")
      other = hear!(bot, %{guest: "chat:43", talk: "chat:8", room: "8"})
      drain()
      assert %{state: :person, run_id: nil} = now(waits)
      assert :silent = waits |> now() |> Mail.reply()
      assert %{state: :answered} = now(other)

      # Given back, the bot answers what waited.
      answers(ctx, "It is on its way.")
      [talk] = talks(bot)
      assert :ok = Scope.destroy(talk, :give_back, ctx.admin)
      drain()
      assert %{state: :answered, answer: "It is on its way."} = now(waits)
      assert talks(bot) == []
    end

    test "has the talk for a day without a message, then the bot answers", ctx do
      bot = bot!(ctx)
      item = hear!(bot)
      Mail.wants_person(item)
      assert %{state: :person} = now(item)
      assert "automation:bot:person" in Enum.map(notices(ctx.admin), & &1.type)
      [talk] = talks(bot)
      assert DateTime.diff(talk.until, DateTime.utc_now(), :hour) in 23..24

      AshOban.Test.schedule_and_run_triggers({BotTalk, :expire})
      assert [_still] = talks(bot)

      answers(ctx, "Here I am again.")
      Ash.Seed.update!(talk, %{until: DateTime.add(DateTime.utc_now(), -1, :minute)})
      AshOban.Test.schedule_and_run_triggers({BotTalk, :expire})
      drain()
      assert talks(bot) == []
      assert %{state: :answered, answer: "Here I am again."} = now(item)
    end
  end

  describe "what a person does with an item" do
    test "giving it wakes the other bot of the team, with a line of who did it", ctx do
      team = team!(ctx)
      bot = bot!(ctx, %{team_id: team.id})
      item = say!(bot, ctx.admin)
      assert {:ok, %{state: :taken}} = Wakes.begin(item)

      act!(item, :give, %{bot_id: team.lead_id, words: "You know refunds."}, ctx.admin)
      answers(ctx, "Fourteen days.")
      drain()

      assert %{state: :answered, bot_id: to, trail: [line]} = now(item)
      assert to == team.lead_id
      assert %{"did" => "give", "words" => "You know refunds."} = line

      stranger = bot!(ctx, %{name: "Alone"})
      waits = say!(bot, ctx.admin, %{wake: false})

      assert {:error, %{errors: [%{field: :bot_id}]}} =
               Scope.update(waits, :give, %{bot_id: stranger.id}, ctx.admin)
    end

    test "later waits for its time, and is let go by nothing else", ctx do
      bot = bot!(ctx)
      item = say!(bot, ctx.admin)
      at = DateTime.add(DateTime.utc_now(), 3, :hour)
      act!(item, :later, %{not_before: at}, ctx.admin)
      drain()
      Wakes.again(now(bot))
      drain()
      assert %{state: :waiting, put_off_by: :person} = now(item)

      assert {:error, %{errors: [%{field: :not_before}]}} =
               Scope.update(
                 now(item),
                 :later,
                 %{not_before: DateTime.add(DateTime.utc_now(), -1, :hour)},
                 ctx.admin
               )

      answers(ctx, "Fourteen days.")
      Ash.Seed.update!(now(item), %{not_before: DateTime.add(DateTime.utc_now(), -1, :minute)})
      AshOban.Test.schedule_and_run_triggers({BotItem, :begin})
      drain()
      assert %{state: :answered} = now(item)
    end

    test "closing tells whoever wrote it, and opening it again wakes the bot once more", ctx do
      person = person!(ctx, [@bots, @knowledge])
      item = ctx |> bot!() |> say!(person, %{wake: false})
      act!(item, :close, %{words: "Not ours."}, ctx.admin)
      assert %{state: :closed, run_id: nil} = now(item)
      assert [%{type: "automation:bot:answered", metadata: %{"item_id" => _id}}] = notices(person)

      assert {:error, _it_ended} = Scope.update(now(item), :later, %{}, ctx.admin)

      answers(ctx, "Fourteen days.")
      act!(item, :reopen, %{}, ctx.admin)
      drain()
      assert %{state: :answered, trail: [_closed, %{"did" => "reopen"}]} = now(item)
    end
  end

  test "a talk of another site is neither taken nor seen", ctx do
    bot = bot!(ctx)
    item = hear!(bot)
    act!(item, :answer, %{answer: "I look into it."}, ctx.admin)

    other = MishkaCmsCore.Test.Factory.create_site!()

    stranger =
      MishkaCmsCore.Test.Factory.create_user_with_permissions!(["*"], site_id: other.id)

    assert {:error, _not_here} = Mail.hear(other.id, %{bot_id: bot.id, text: "Hi", kind: :work})
    assert [] = Ash.read!(BotTalk, actor: stranger, tenant: other.id)
    assert {:error, _refused} = Scope.destroy(hd(talks(bot)), :give_back, stranger)
    assert [_still] = talks(bot)
    refute_received {:ai_stand_in, _port, _asked}
  end
end
