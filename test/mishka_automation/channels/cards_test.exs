# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.CardsTest do
  @moduledoc """
  A decision card in a chat (#22, `MishkaAutomation.Channels.Cards`): who may answer it there, once,
  which card only the admin answers, and what the message says once it ended.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{ChannelDelivery, Events, Run, Scope, Wait}
  alias MishkaAutomation.Channels.Practice.World

  @omar %{id: "42", name: "Omar Haddad"}

  defmodule FollowsCards do
    @moduledoc "A plugin that shows the cards elsewhere: it tells the test what it heard."
    use MishkaInstaller.Event.Hook,
      event: "automation:decision:changed",
      initial: %{priority: 90}

    @impl true
    def call(%{card: card, what: what} = data) do
      send(Process.whereis(__MODULE__), {:card, what, card.id})
      {:reply, data}
    end
  end

  setup :serve_localhost!
  setup :automation_site

  # A group that shows the cards, with Lena the site's admin and Omar somebody without rights.
  setup ctx do
    chat = connect_chat!(ctx, plays: ctx[:plays] || "practice")
    say(chat, "/ask hello", in: group())
    drain()
    link!(chat, ctx.admin)
    link!(chat, create_user_with_permissions!([], site_id: ctx.site.id), as: @omar)
    room = Enum.find(rooms(chat), &(&1.kind == :group))
    {:ok, room} = Scope.update(room, :arrange, %{cards?: true}, ctx.admin)
    %{chat: chat, room: room}
  end

  defp approval(ctx),
    do: %{
      "id" => "ask",
      "group" => "one",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{
        "prompt" => "Publish it?",
        "title" => "The mug",
        "body" => "**Blue** mugs",
        "answered_by" => ["user:" <> ctx.admin.id]
      }
    }

  defp refund,
    do: %{
      "id" => "refund",
      "group" => "one",
      "type" => "delay",
      "name" => "Refund",
      "risk_class" => "payments",
      "settings" => %{"seconds" => 1}
    }

  defp asks!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Publish"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => [step]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: at_level!(workflow, 4).id}, opts(ctx))
    drain()
    run
  end

  defp press!(ctx, label, opts \\ []) do
    200 = press_button(ctx.chat, label, [in: group()] ++ opts)
    drain()
  end

  defp said(ctx), do: ctx.chat |> lines(in: group()) |> List.last() |> elem(1)

  defp card_line(ctx) do
    {:ok, bot} = World.bot(ctx.chat.token)
    Enum.find(bot.rooms[group().id].lines, &(&1.text =~ "The mug"))
  end

  defp labels(line), do: Enum.map(line.buttons, & &1["label"])

  defp card(ctx) do
    [card] = Ash.read!(Wait, tenant: ctx.site.id, authorize?: false, page: false)
    card
  end

  # Telegram takes one message a second in a room: as if that second went by.
  defp a_second_later! do
    past = DateTime.add(DateTime.utc_now(), -5)
    MishkaAutomation.Repo.update_all(ChannelDelivery, set: [sent_at: past])
    waiting = from(job in Oban.Job, where: job.state == "scheduled")
    MishkaAutomation.Repo.update_all(waiting, set: [scheduled_at: past])
    drain(scheduled: DateTime.utc_now())
  end

  defp run(ctx, %{id: id}), do: Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false)
  defp note(ctx), do: ctx.chat |> events() |> List.last() |> Map.fetch!(:note)

  test "a linked person who may answer it does, and the run goes on", ctx do
    run = asks!(ctx, approval(ctx))
    assert ["Approve", "Reject" | _link] = labels(card_line(ctx))

    press!(ctx, "Approve")
    assert %{state: :answered, answered_by_id: by} = card(ctx)
    assert by == ctx.admin.id
    assert run(ctx, run).state == :succeeded

    line = card_line(ctx)
    assert line.buttons == []
    assert line.text =~ "Approved by"
    assert said(ctx) == "Approved."
  end

  test "a guest, and a linked person without the right, are refused", ctx do
    run = asks!(ctx, approval(ctx))
    press!(ctx, "Approve", as: %{id: "77", name: "Somebody"})
    assert said(ctx) =~ "is not linked"
    press!(ctx, "Approve", as: @omar)
    assert said(ctx) == "This decision is not one you may answer."
    assert note(ctx) == "A decision card did not take the answer."

    assert card(ctx).state == :open
    assert run(ctx, run).state == :waiting
    assert ["Approve", "Reject" | _link] = labels(card_line(ctx))
  end

  test "a button that is pressed twice answers once", ctx do
    asks!(ctx, approval(ctx))
    {:ok, bot} = World.bot(ctx.chat.token)
    line = List.last(bot.rooms[group().id].lines)
    [approve, reject | _link] = line.buttons

    for button <- [approve, approve, reject],
        do: World.press(ctx.chat.token, group(), person(), line.id, button["action"])

    drain()
    assert %{state: :answered, answer: %{"answer" => "approved"}} = card(ctx)
    assert note(ctx) =~ "does not wait any more"
  end

  test "its code counts on its own message and in its own room alone", ctx do
    asks!(ctx, approval(ctx))
    line = card_line(ctx)
    [%{"action" => action} | _more] = line.buttons

    World.press(ctx.chat.token, group(), person(), "another", action)
    World.press(ctx.chat.token, room(), person(), line.id, action)
    World.press(ctx.chat.token, group(), person(), line.id, "c:wrong:yes")
    drain()

    assert card(ctx).state == :open
    assert note(ctx) == "A button that does not work any more."
  end

  test "a risky step is answered in the admin only, and the message says so", ctx do
    asks!(ctx, refund())
    assert card(ctx).risk_class == "payments"
    {:ok, bot} = World.bot(ctx.chat.token)
    line = List.last(bot.rooms[group().id].lines)
    assert line.text =~ "answered in the admin only"
    refute "Approve" in labels(line)
  end

  test "an account whose rule says so shows a card without its buttons", ctx do
    step(ctx.chat, :rule, ctx.admin, %{answer: "admin"})
    asks!(ctx, approval(ctx))
    refute "Approve" in labels(card_line(ctx))
  end

  test "a card put there before the rule was changed is not answered there any more", ctx do
    asks!(ctx, approval(ctx))
    step(ctx.chat, :rule, ctx.admin, %{answer: "admin"})
    press!(ctx, "Approve")
    assert card(ctx).state == :open
    assert said(ctx) =~ "in the admin only"
  end

  test "a card answered in the admin says so in the chat", ctx do
    asks!(ctx, approval(ctx))
    answer = %{"answer" => "rejected", "note" => "Not yet"}
    {:ok, _answered} = MishkaAutomation.answer_wait(card(ctx), answer, opts(ctx))
    drain()
    line = card_line(ctx)
    assert line.buttons == []
    assert line.text =~ "Rejected by"
    refute line.text =~ "Not yet"
  end

  test "an agent's call about a record says none of its words in a room, whomever it acts as",
       ctx do
    hub_card!(ctx, ctx.admin)
    drain()
    assert said(ctx) =~ "An agent wants to change a page"
    assert said(ctx) =~ "The rest of it is in the admin."
    refute said(ctx) =~ ~r/mug|claude/i
  end

  test "an agent's call about something only one person may read is in no room, as nothing at all",
       ctx do
    before = lines(ctx.chat, in: group())
    hub_card!(ctx, ctx.admin, nil, %{"own" => true, "own_of" => "Lena"})
    drain()
    assert lines(ctx.chat, in: group()) == before
  end

  test "who does not read every card of the site shows none in a room", ctx do
    write = "admin:dashboard:automation:channels:write"
    writer = create_user_with_permissions!([write], site_id: ctx.site.id)
    {:ok, room} = Scope.update(ctx.room, :arrange, %{cards?: false}, writer)
    assert {:error, refused} = Scope.update(room, :arrange, %{cards?: true}, writer)
    assert Exception.message(refused) =~ "reads every decision card"
  end

  test "a room that does not show the cards, and another site's, hear nothing", ctx do
    {:ok, _room} = Scope.update(ctx.room, :arrange, %{cards?: false}, ctx.admin)
    asks!(ctx, approval(ctx))
    assert card_line(ctx) == nil

    {:ok, _room} = Scope.update(ctx.room, :arrange, %{cards?: true}, ctx.admin)
    other = automation_site(%{})
    asks!(other, approval(other))
    assert card_line(ctx) == nil
  end

  test "a plugin hears that a card is asked, that it ended, and that its answer was taken back",
       ctx do
    Process.register(self(), FollowsCards)
    :ok = plug_in(Events.decision_changed(), FollowsCards)
    %{workflow: workflow} = live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin)
    asked = %{workflow_id: workflow.id, title: "Go up", decision: %{"from" => 1, "to" => 2}}
    Ash.create!(Wait, asked, action: :open_level, tenant: ctx.site.id, authorize?: false)
    %{id: id} = card(ctx)
    assert_received {:card, :asked, ^id}

    refused = %{answer: %{"answer" => "rejected", "note" => "Not yet"}}
    {:ok, done} = Scope.update(card(ctx), :answer, refused, ctx.admin)
    assert_received {:card, :ended, ^id}

    {:ok, _open} = Scope.update(done, :undo_level_answer, %{}, ctx.admin)
    assert_received {:card, :again, ^id}
    refute_received {:card, _another, _id}

    drain()
    {:ok, bot} = World.bot(ctx.chat.token)
    line = List.last(bot.rooms[group().id].lines)
    assert line.text =~ "taken back"
    refute "Approve" in labels(line)
  end

  @tag plays: "telegram"
  test "on Telegram it goes the same way", ctx do
    run = asks!(ctx, approval(ctx))
    press!(ctx, "Approve")
    assert card(ctx).state == :answered
    assert run(ctx, run).state == :succeeded
    a_second_later!()
    assert card_line(ctx).buttons == []
    assert card_line(ctx).text =~ "Approved by"
  end

  @tag plays: "discord"
  test "on Discord too, and a refusal is shown to whoever pressed alone", ctx do
    run = asks!(ctx, approval(ctx))
    press!(ctx, "Approve", as: %{id: "77", name: "Somebody"})
    a_second_later!()
    {:ok, bot} = World.bot(ctx.chat.token)
    assert %{only_for: "77", text: text} = List.last(bot.rooms[group().id].lines)
    assert text =~ "is not linked"
    assert card(ctx).state == :open

    press!(ctx, "Approve")
    assert card(ctx).state == :answered
    assert run(ctx, run).state == :succeeded
    a_second_later!()
    assert card_line(ctx).buttons == []
    assert card_line(ctx).text =~ "Approved by"
  end
end
