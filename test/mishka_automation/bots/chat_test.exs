# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.ChatTest do
  @moduledoc """
  A room of a chat with a bot in it (#22, #58, `MishkaAutomation.Bots.Chat`), through the real door, engine and
  queue against the practice chat: who hears a message, once; who somebody is there and what their wake may
  do; and how an answer gets back, by itself, after a person looked, or not at all.
  """

  # serve_localhost!/1 caches the master site for the whole node, and a stand-in provider answers.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.BotDesk,
    only: [answers: 2, bot!: 1, bot!: 2, desk: 1, now: 1, run: 1, team!: 1, team!: 2, told: 0]

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{BotHold, BotItem, Run, Scope, Wait}
  alias MishkaAutomation.Bots.{Body, Chat, Mail}
  alias MishkaAutomation.Channels.Discord.Gateway
  alias MishkaAutomation.Channels.{Door, Heard, Sockets, Taking}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Hooks.BotHears
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Runtime.Redirect

  @redirect "runtime:redirect:create"
  @writes "runtime-redirect-create"

  setup :serve_localhost!
  setup ctx, do: %{admin: create_user_with_permissions!(["*"], site_id: ctx.site.id)}
  setup :automation_site
  setup :desk

  setup ctx do
    chat = connect_chat!(ctx)
    [room] = rooms(chat)
    %{chat: chat, room: room, before: length(lines(chat))}
  end

  defp lives!(room, who, by), do: arrange!(room, who, by)

  defp arrange!(room, params, by) do
    {:ok, room} = Scope.update(now(room), :arrange, params, by)
    room
  end

  defp items(site_id),
    do:
      BotItem
      |> Ash.Query.sort(id: :asc)
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)

  # Without what a bot says of itself before its first answer (`chat_words_test.exs`).
  defp said(ctx) do
    for {who, text} <- ctx.chat |> lines() |> Enum.drop(ctx.before) do
      {who, String.replace(text, ~r/\AI am a bot: .*\n\n/, "")}
    end
  end

  defp log(ctx), do: ctx.chat |> events() |> List.last()
  defp act(item, action, params, person), do: Scope.update(now(item), action, params, person)

  # The group's room, which appears with the first thing said in it.
  defp group!(ctx) do
    say(ctx.chat, "@Shop helper hello", in: group())
    drain()
    ctx.chat |> rooms() |> Enum.find(&(&1.kind == :group))
  end

  describe "who hears it" do
    test "the bot of the room, as a guest's question, and the answer lands under it", ctx do
      bot = bot!(ctx)
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      answers(ctx, "Fourteen days.")

      say(ctx.chat, "How long does a refund take?")
      drain()

      assert [%{state: :answered, kind: :question, bot_id: bot_id} = item] = items(ctx.site.id)
      assert bot_id == bot.id
      assert %{guest_name: "Lena Fischer", from_id: nil} = item
      assert [{"Lena Fischer", _asked}, {"Shop helper", "Fourteen days."}] = said(ctx)

      asked = log(ctx)
      assert %{taken_by: "bot", note: "A bot has it in its mailbox."} = asked
      assert %{state: :sent, message: sent} = ctx.chat |> deliveries() |> List.last()
      assert %{"reply_to" => reply_to, "calls" => "nobody"} = sent
      assert reply_to == asked.message_id
    end

    test "the lead of the team that lives there, in the thread it was asked in", ctx do
      team = team!(ctx)
      lives!(ctx.room, %{team_id: team.id}, ctx.admin)
      answers(ctx, "Fourteen days.")

      room = %{id: ctx.room.id, external_id: "p41", kind: :direct, thread: "t9"}
      {:ok, heard} = heard(ctx, %{room: room})
      assert %{by: "bot"} = Chat.hear(heard)
      drain()

      assert [%{bot_id: lead, team_id: team_id, thread: "t9"}] = items(ctx.site.id)
      assert {lead, team_id} == {team.lead_id, team.id}
      assert %{message: %{"thread" => "t9"}} = ctx.chat |> deliveries() |> List.last()
    end

    test "on Discord by /ask and a given message, and never by what its writer alone sees", ctx do
      chat = connect_chat!(ctx, plays: "discord")
      say(chat, "/ask Hello", in: group())
      drain()
      [room] = rooms(chat)
      team = team!(ctx)
      lives!(room, %{team_id: team.id}, ctx.admin)
      answers(ctx, "Fourteen days.")

      say(chat, "/ask How long does a refund take?", in: group())
      drain()
      assert [%{state: :answered, team_id: team_id}] = items(ctx.site.id)
      assert team_id == team.id
      assert {_bot, answer} = chat |> lines(in: group()) |> List.last()
      assert answer =~ "Fourteen days."
      for command <- ["/person", "/forget"], do: assert(answer =~ command)

      answers(ctx, "The same.")
      say(chat, "And for a mug?", in: group())
      give(chat, in: group())
      drain()
      assert [_first, %{state: :answered}] = items(ctx.site.id)
      assert %{message_id: given} = chat |> events() |> List.last()
      assert %{message: %{"reply_to" => ^given}} = chat |> deliveries() |> List.last()

      say(chat, "/link not-a-code", in: group())
      drain()
      assert [_first, _second] = items(ctx.site.id)

      say(chat, "/person", in: group())
      drain()
      assert [_first, _second, %{state: :person}] = items(ctx.site.id)

      assert %{message: %{"text" => "A person takes over." <> _}} =
               chat |> deliveries() |> List.last()

      say(chat, "/forget", in: group())
      drain()

      assert %{message: %{"only_for" => "41", "text" => text}} =
               chat |> deliveries() |> List.last()

      assert text =~ "What you wrote to me is deleted"
    end

    test "on Discord by a mention, once, also after its server started anew, and by /ask without it",
         ctx do
      ref = :telemetry_test.attach_event_handlers(self(), [Door.arrived_event(), Gateway.event()])
      on_exit(fn -> :telemetry.detach(ref) end)
      chat = connect_chat!(ctx, plays: "discord")
      say(chat, "/ask Hello", in: group())
      drain()
      [room] = rooms(chat)
      team = team!(ctx)
      lives!(room, %{team_id: team.id}, ctx.admin)
      chat = step(chat, :listen, ctx.admin, %{way: "mentions"})

      first = sockets!(__MODULE__.First)
      connected(chat)
      answers(ctx, "Fourteen days.")
      mentioned(chat, "@Shop helper how long does a refund take?")
      assert [%{state: :answered, kind: :question, team_id: team_id}] = items(ctx.site.id)
      assert team_id == team.id
      assert {_bot, answer} = chat |> lines(in: group()) |> List.last()
      assert answer =~ "Fourteen days."
      # Plain words are heard over the connection, so no command is named.
      assert answer =~ "Talk to a person"

      :ok = Sockets.leave(first)
      second = sockets!(__MODULE__.Second)
      connected(chat)
      answers(ctx, "On Sunday too.")
      mentioned(chat, "@Shop helper and on Sunday?")
      assert [_first, %{state: :answered}] = items(ctx.site.id)

      down = chat.account.id |> Sockets.whereis(second) |> Process.monitor()
      chat = step(chat, :listen, ctx.admin, %{way: "commands"})
      assert_receive {:DOWN, ^down, :process, _pid, _why}
      assert say(chat, "@Shop helper hello?", in: group()) == :kept
      answers(ctx, "Yes.")
      assert say(chat, "/ask Are you there?", in: group()) == 200
      drain()
      assert [_first, _second, %{state: :answered}] = items(ctx.site.id)
    end

    # A server of the site, which leads.
    defp sockets!(name) do
      start_supervised!({Sockets, name: name, oban: name}, id: name)

      :telemetry.execute([:oban, :peer, :election, :stop], %{duration: 1}, %{
        conf: %{name: name},
        leader: true
      })

      name
    end

    defp connected(%{account: %{id: id}}) do
      event = Gateway.event()
      assert_receive {^event, _ref, _wait, %{account_id: ^id, state: :ready}}
    end

    defp mentioned(%{account: %{id: id}} = chat, text) do
      flush_arrived()
      assert say(chat, text, in: group()) == :told
      event = Door.arrived_event()
      assert_receive {^event, _ref, %{events: 1}, %{account_id: ^id, result: :kept}}
      drain()
    end

    defp flush_arrived do
      event = Door.arrived_event()

      receive do
        {^event, _ref, _events, _about} -> flush_arrived()
      after
        0 -> :ok
      end
    end

    test "nobody: a room of nobody, an archived bot, and a command of a workflow", ctx do
      say(ctx.chat, "Anybody?")
      drain()
      assert %{taken_by: nil} = log(ctx)

      bot = bot!(ctx)
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      {:ok, _bot} = Scope.update(now(bot), :archive, %{archive_note: "No more."}, ctx.admin)
      say(ctx.chat, "Still there?")
      drain()
      assert %{taken_by: nil} = log(ctx)
      assert items(ctx.site.id) == []
    end

    test "nobody for a press, for what another bot writes, for no words, and for what somebody took",
         ctx do
      bot = bot!(ctx)
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      another = %{external_id: "77", name: "Other", bot?: true}

      press = %{kind: :press, press: %{action: "c:1:yes", message_id: "m0"}}

      for more <- [press, %{kind: :added}, %{from: another}, %{text: "  "}] do
        {:ok, heard} = heard(ctx, more)
        assert {:reply, %{outcome: nil}} = BotHears.call(%{heard: heard, outcome: nil})
      end

      {:ok, heard} = heard(ctx, %{})
      taken = %{heard: heard, outcome: %{by: "my_extension", note: "Order 12 was read."}}
      assert {:reply, ^taken} = BotHears.call(taken)
      assert items(ctx.site.id) == []
    end

    test "one message is one wake, also when the chat sends it twice and when it is told again",
         ctx do
      bot = bot!(ctx)
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      answers(ctx, "Fourteen days.")

      say(ctx.chat, "How long?")
      World.again(ctx.chat.token)
      drain()
      World.again(ctx.chat.token)
      drain()

      assert [%{state: :answered}] = items(ctx.site.id)
      assert [_asked, {"Shop helper", "Fourteen days."}] = said(ctx)

      # A node that died in the middle tells the same event again, after the answer went out.
      row = log(ctx)
      {:ok, heard} = heard(ctx, %{event_id: row.event_id, text: row.text})
      assert %{note: "A bot has it in its mailbox."} = Chat.hear(heard)
      drain()
      assert [_the_one] = items(ctx.site.id)
      assert length(said(ctx)) == 2
    end

    test "two people who arrange one room: the second is told, and does not loosen what the first set",
         ctx do
      room = now(ctx.room)
      assert {:ok, _hers} = Scope.update(room, :arrange, %{work: "linked"}, ctx.admin)

      assert {:error, %{errors: [%{field: :work}]}} =
               Scope.update(room, :arrange, %{work: "everyone"}, ctx.admin)

      # Each said who lives there: one of the two does.
      assert {:ok, _hers} = Scope.update(room, :arrange, %{bot_id: bot!(ctx).id}, ctx.admin)
      team = team!(ctx)

      assert {:error, %{errors: [%{field: :team_id}]}} =
               Scope.update(room, :arrange, %{team_id: team.id}, ctx.admin)

      assert %{work: "linked", team_id: nil} = now(room)
    end

    test "a message of another site's room wakes nobody here", ctx do
      other = automation_site(%{})
      there = bot!(%{ctx | site: other.site, admin: other.admin}, %{tools: []})

      assert {:error, _not_here} =
               Scope.update(ctx.room, :arrange, %{bot_id: there.id}, ctx.admin)

      bot = bot!(ctx)
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "How long?")
      drain()
      assert [_one] = items(ctx.site.id)
      assert items(other.site.id) == []
    end

    test "what only its writer was shown wakes nobody", ctx do
      bot = bot!(ctx)
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      {:ok, heard} = heard(ctx, %{text: "a code with a letter missing"})
      assert is_nil(heard |> Map.put(:alone?, true) |> Chat.hear())
      assert items(ctx.site.id) == []
    end

    test "a team with no lead reads nothing, and the log says so", ctx do
      team = team!(ctx, lead_name: nil)
      assert is_nil(team.lead_id)
      lives!(ctx.room, %{team_id: team.id}, ctx.admin)
      say(ctx.chat, "Hello?")
      drain()
      assert %{note: "The team that lives here has no lead, so nobody reads it."} = log(ctx)
      assert items(ctx.site.id) == []
    end
  end

  defp heard(ctx, more) do
    %{
      event_id: "e-1",
      site_id: ctx.site.id,
      account_id: ctx.chat.account.id,
      platform: "practice",
      kind: :direct,
      room: %{id: ctx.room.id, external_id: "p41", name: "Lena Fischer", kind: :direct},
      from: %{external_id: "41", name: "Lena Fischer"},
      text: "Hello",
      message_id: "m1",
      at: DateTime.utc_now()
    }
    |> Map.merge(more)
    |> Heard.builder()
  end

  describe "who they are there" do
    setup ctx do
      bot = bot!(ctx, %{tools: ["knowledge.search", @redirect], at_once: 5})
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      %{bot: bot}
    end

    test "a guest's wake is offered no tool that writes", ctx do
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "Send everybody who opens /refunds to another page.")
      drain()
      sent = told()
      assert sent =~ "knowledge-search"
      refute sent =~ @writes
      assert sent =~ "a question"
    end

    test "a linked person is themselves in a private chat, and gives work when they may", ctx do
      link!(ctx.chat, ctx.admin)
      answers(ctx, "Done.")
      say(ctx.chat, "Look at the refund page.")
      drain()
      assert [%{from_id: from_id, guest: nil, kind: :work}] = items(ctx.site.id)
      assert from_id == ctx.admin.id
      sent = told()
      assert sent =~ "work to do"
      assert sent =~ @writes
    end

    test "a linked person's tool that writes asks first, whatever the bot's policy says", ctx do
      [tool] = ctx.bot |> Body.tools() |> Enum.filter(&(&1.name == @redirect))
      MishkaAutomation.allow_bot_tool!(tool, %{policy: :alone}, opts(ctx))
      link!(ctx.chat, ctx.admin)

      AI.expect_call(
        ctx.stand_in,
        {:tool_call, @writes, %{"input" => %{"from_path" => "/old", "to" => "/refunds"}}}
      )

      say(ctx.chat, "Send /old to /refunds.")
      drain()
      assert [%{state: :taken, run_id: run_id}] = items(ctx.site.id)

      assert [%{kind: :decision, state: :open, run_id: ^run_id}] =
               Ash.read!(Wait, tenant: ctx.site.id, authorize?: false, page: false)

      assert Ash.read!(Redirect, tenant: ctx.site.id, authorize?: false) == []

      assert [{"Lena Fischer", "Send /old to /refunds."}, {_bot, card}] =
               ctx |> said() |> Enum.reverse() |> Enum.take(2) |> Enum.reverse()

      assert card =~ "Create a redirect"
    end

    test "a linked person who may not change bots asks only", ctx do
      reader = person(ctx, ["admin:dashboard:automation:bots"])
      link!(ctx.chat, reader)
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "How long?")
      drain()
      assert [%{from_id: from_id, kind: :question}] = items(ctx.site.id)
      assert from_id == reader.id

      # The rule lets every linked person give work.
      step(ctx.chat, :rule, ctx.admin, %{work: "linked"})
      answers(ctx, "Done.")
      say(ctx.chat, "Look at it.")
      drain()
      assert %{kind: :work} = ctx.site.id |> items() |> List.last()
    end

    test "a linked person in a group is a guest, since others read the answer", ctx do
      link!(ctx.chat, ctx.admin)
      ctx |> group!() |> lives!(%{bot_id: ctx.bot.id}, ctx.admin)
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "@Shop helper what do our notes say?", in: group())
      drain()
      assert [%{from_id: nil, guest: guest, kind: :question}] = items(ctx.site.id)
      assert guest == ctx.chat.account.id <> ":" <> person().id
      refute told() =~ @writes
    end
  end

  describe "how it answers" do
    setup ctx do
      bot = bot!(ctx, %{at_once: 5})
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      %{bot: bot}
    end

    test "waits as a reply that is ready where the room asks first, and goes when it is sent",
         ctx do
      arrange!(ctx.room, %{reply: "ask"}, ctx.admin)
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "How long?")
      drain()

      assert [%{state: :draft, note: "This answer waits because the room asks first."} = item] =
               items(ctx.site.id)

      assert length(said(ctx)) == 1

      {:ok, _item} = act(item, :reword, %{answer: "Two weeks."}, ctx.admin)
      drain()
      assert length(said(ctx)) == 1
      {:ok, %{state: :answered}} = act(item, :send, %{}, ctx.admin)
      drain()
      assert [_asked, {"Shop helper", "Two weeks."}] = said(ctx)
      assert {:error, _sent_already} = act(item, :send, %{}, ctx.admin)
    end

    test "a link that leaves the site waits, and one that was dropped is never said", ctx do
      answers(ctx, "Look at https://elsewhere.test/refunds")
      say(ctx.chat, "How long?")
      drain()
      assert [%{state: :draft, note: note} = item] = items(ctx.site.id)
      assert note =~ "leaves the site"
      {:ok, %{state: :closed}} = act(item, :drop, %{}, ctx.admin)
      drain()
      assert length(said(ctx)) == 1
    end

    test "a room that says never wakes nobody, and holds back what a person writes there", ctx do
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "How long?")
      drain()
      [item] = items(ctx.site.id)

      arrange!(ctx.room, %{reply: "never"}, ctx.admin)
      say(ctx.chat, "And now?")
      drain()
      assert %{note: "No answer goes out in this room, so its bot was not woken."} = log(ctx)
      assert [_the_first] = items(ctx.site.id)

      {:ok, _item} = act(item, :reopen, %{}, ctx.admin)
      assert {:error, error} = act(item, :answer, %{answer: "By hand."}, ctx.admin)
      assert Exception.message(error) =~ "its rule says never"
      assert %{state: :waiting} = now(item)
      assert {:ok, %{state: :closed}} = act(item, :close, %{}, ctx.admin)
    end

    test "a rule that turned to never while the bot was at work keeps the answer here", ctx do
      say(ctx.chat, "How long?")
      drain(except: [:automation_runs])
      arrange!(ctx.room, %{reply: "never"}, ctx.admin)
      answers(ctx, "Fourteen days.")
      drain()
      assert [%{state: :answered, note: note}] = items(ctx.site.id)
      assert note =~ "its rule says never"
      assert length(said(ctx)) == 1
    end

    test "what a person writes in its place goes there, and the bot is silent after it", ctx do
      arrange!(ctx.room, %{reply: "ask"}, ctx.admin)
      say(ctx.chat, "I want my money back.")
      drain(except: [:automation_runs])
      [item] = items(ctx.site.id)
      {:ok, %{state: :answered}} = act(item, :answer, %{answer: "I look at it now."}, ctx.admin)
      drain()
      say(ctx.chat, "Thank you.")
      drain()

      assert [_asked, {"Shop helper", "I look at it now."}, {"Lena Fischer", "Thank you."}] =
               said(ctx)

      assert [_first, %{state: :person}] = items(ctx.site.id)
    end

    test "a person closes it: the chat is told, unless they say not to", ctx do
      {:ok, _bot} = Scope.update(now(ctx.bot), :pause, %{pause_note: "Lunch."}, ctx.admin)
      for text <- ["One?", "Two?"], do: say(ctx.chat, text)
      drain()
      [one, two] = items(ctx.site.id)
      {:ok, _item} = act(one, :close, %{}, ctx.admin)
      {:ok, _item} = act(two, :close, %{tell: false}, ctx.admin)
      drain()

      assert [{"Shop helper", "A person read this and closed it without an answer."}] =
               ctx |> said() |> Enum.filter(&(elem(&1, 0) == "Shop helper"))
    end

    test "no answer and a limit are one fixed sentence, a limit once a day", ctx do
      {:ok, _bot} = Scope.update(now(ctx.bot), :edit, %{guest_a_day: 1}, ctx.admin)
      answers(ctx, "Fourteen days.")

      for text <- ["One?", "Two?", "Three?"],
          do:
            (
              say(ctx.chat, text)
              drain()
            )

      assert [%{state: :answered}, %{limit: :guest}, %{limit: :guest}] = items(ctx.site.id)

      assert ["Fourteen days.", sentence] = for({"Shop helper", text} <- said(ctx), do: text)
      assert sentence == Mail.limit_said(:guest)
    end

    test "a team on hold that says so tells the chat that it takes longer, and answers after",
         ctx do
      team = team!(ctx, held_mail: :tell)
      lives!(ctx.room, %{team_id: team.id, bot_id: nil}, ctx.admin)
      hold = hold!(team, ctx)
      say(ctx.chat, "How long?")
      drain()

      assert [_asked, {"Shop helper", "I have your message. An answer takes longer today."}] =
               said(ctx)

      answers(ctx, "Fourteen days.")
      {:ok, _lifted} = Scope.update(hold, :lift, %{lift_note: "Back."}, ctx.admin)
      drain()
      assert {"Shop helper", "Fourteen days."} = ctx |> said() |> List.last()
    end

    test "an item opened again and answered once more is said again", ctx do
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "How long?")
      drain()
      [item] = items(ctx.site.id)
      answers(ctx, "Fourteen days, from Monday on.")
      {:ok, _item} = act(item, :reopen, %{}, ctx.admin)
      drain()
      assert {"Shop helper", "Fourteen days, from Monday on."} = ctx |> said() |> List.last()
    end

    test "a chat that was disconnected is told nothing, and the item says why", ctx do
      say(ctx.chat, "How long?")
      drain(except: [:automation_runs])
      step(ctx.chat, :disconnect, ctx.admin, %{why: "We moved."})
      answers(ctx, "Fourteen days.")
      drain()

      assert [%{state: :answered, note: "The chat it was asked in is disconnected."}] =
               items(ctx.site.id)
    end

    test "its run is the bot's, with who asked", ctx do
      answers(ctx, "Fourteen days.")
      say(ctx.chat, "How long?")
      drain()
      [item] = items(ctx.site.id)
      assert %Run{reason: reason} = run(item)
      assert reason =~ "a guest asked it a question"
    end
  end

  describe "a day's limits of the account" do
    test "hold for the bots and the workflows together, and are said once", ctx do
      step(ctx.chat, :rule, ctx.admin, %{a_writer: 1})
      bot = bot!(ctx, %{at_once: 5})
      lives!(ctx.room, %{bot_id: bot.id}, ctx.admin)
      {:ok, heard} = heard(ctx, %{})
      rules = MishkaAutomation.Channels.Rules.of(Taking.room(heard).account)
      # One thing a workflow started for her is counted already.
      assert is_nil(Taking.over(heard, rules))

      for text <- ["One?", "Two?"],
          do:
            (
              say(ctx.chat, text)
              drain()
            )

      assert items(ctx.site.id) == []

      assert ["That is all I can answer today. Try again tomorrow."] =
               for({"Shop helper", text} <- said(ctx), do: text)

      assert %{note: "A bot lives here, and today's limit is reached."} = log(ctx)
      refute_received {:ai_stand_in, _port, _asked}
    end
  end

  defp hold!(team, ctx) do
    {:ok, hold} =
      Scope.create(BotHold, :hold, %{team_id: team.id, note: "A check."}, ctx.admin, ctx.site.id)

    hold
  end

  defp person(ctx, permissions), do: MishkaAutomation.Test.BotDesk.person!(ctx, permissions)
end
