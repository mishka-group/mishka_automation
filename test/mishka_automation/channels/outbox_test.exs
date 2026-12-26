# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.OutboxTest do
  @moduledoc "What the site says in a room of a chat (#48): in order, once, and as the chat ends it."

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{ChannelDelivery, Channels, Scope}
  alias MishkaAutomation.Channels.Outbox

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    chat = connect_chat!(ctx)
    [room] = rooms(chat)
    %{chat: chat, room: room, before: length(lines(chat))}
  end

  defp ask(ctx, text, key \\ nil) do
    {:ok, id} = Channels.deliver(ctx.site.id, ctx.room.id, %{text: text}, key || text)
    id
  end

  # What the bot said since the chat was connected.
  defp said(ctx), do: ctx.chat |> lines() |> Enum.drop(ctx.before) |> Enum.map(&elem(&1, 1))

  defp states(ctx), do: ctx.chat |> deliveries() |> Enum.map(& &1.state)

  # What the log of the Control room says of the chat.
  defp logged(ctx) do
    MishkaAutomation.RunEvent
    |> Ash.Query.for_read(:log, %{source: "channel"}, tenant: ctx.site.id, authorize?: false)
    |> Ash.Query.load(:level)
    |> Ash.read!(page: false)
    |> Enum.map(&{&1.kind, &1.level, &1.message})
  end

  # The time a message waits for has passed: its own job comes, and the minute's scheduler.
  defp later(ctx) do
    query = from(row in ChannelDelivery, where: row.account_id == ^ctx.chat.account.id)
    # The database's now is the start of the test's transaction.
    past = DateTime.add(DateTime.utc_now(), -1, :hour)
    MishkaAutomation.Repo.update_all(query, set: [send_after: past])
    waiting = from(job in Oban.Job, where: job.state == "scheduled")
    MishkaAutomation.Repo.update_all(waiting, set: [scheduled_at: past])
    AshOban.schedule(ChannelDelivery, :send)
    drain(scheduled: DateTime.utc_now())
  end

  test "ten messages reach one room in the order they were asked for", ctx do
    watch_telemetry([Outbox.delivery_event()])
    texts = for number <- 1..10, do: "Message #{number}"
    for text <- texts, do: ask(ctx, text)
    assert said(ctx) == []

    drain()
    assert said(ctx) == texts
    assert Enum.uniq(states(ctx)) == [:sent]
    assert [%{message_ids: [_id], sent_at: %DateTime{}} | _rest] = deliveries(ctx.chat)
    assert_received {_event, _ref, %{ms: _ms}, %{outcome: :sent, tries: 0} = told}
    refute inspect(told) =~ "Message"
  end

  test "a job that comes before its turn sends nothing", ctx do
    ask(ctx, "First")
    ask(ctx, "Second")
    [_first, second] = deliveries(ctx.chat)
    assert {:ok, %{state: :queued}} = Outbox.send(second)
    assert said(ctx) == []
    drain()
    assert said(ctx) == ["First", "Second"]
  end

  test "one key is one message, in each room", ctx do
    assert ask(ctx, "Live", "post:1") == ask(ctx, "Live again", "post:1")
    drain()
    assert ask(ctx, "And again", "post:1") == hd(deliveries(ctx.chat)).id
    drain()
    assert said(ctx) == ["Live"]
  end

  test "a chat that names a time gets nothing before it, and everything in order after it", ctx do
    answer_with(ctx.chat, {:wait, 30})
    ask(ctx, "First")
    ask(ctx, "Second")
    drain()

    assert [%{state: :queued, tries: 1, send_after: at}, %{state: :queued, tries: 0}] =
             deliveries(ctx.chat)

    assert DateTime.diff(at, DateTime.utc_now()) in 25..30
    answer_with(ctx.chat, :ok)
    AshOban.schedule(ChannelDelivery, :send)
    drain()
    assert said(ctx) == []

    later(ctx)
    assert said(ctx) == ["First", "Second"]
  end

  test "a chat that is down is asked again, and after a day the message failed", ctx do
    answer_with(ctx.chat, :down)
    ask(ctx, "First")
    drain()
    assert [%{state: :queued, down_since: %DateTime{}, note: note}] = deliveries(ctx.chat)
    assert note == "The practice chat is down."

    query = from(row in ChannelDelivery, where: row.account_id == ^ctx.chat.account.id)
    yesterday = DateTime.add(DateTime.utc_now(), -25, :hour)
    MishkaAutomation.Repo.update_all(query, set: [down_since: yesterday])
    later(ctx)
    assert [%{state: :failed, note: ^note, down_since: nil}] = deliveries(ctx.chat)
  end

  test "a refused message ends there and the next one goes on", ctx do
    answer_with(ctx.chat, :gone)
    ask(ctx, "First")
    drain()
    answer_with(ctx.chat, :ok)
    ask(ctx, "Second")
    drain()
    assert states(ctx) == [:failed, :sent]
    assert said(ctx) == ["Second"]

    # The log says it once, with nobody's name and none of the words.
    assert [{"channel_refused", :error, line}] = logged(ctx)
    assert line =~ "A private chat"
    refute line =~ "Lena"
    refute line =~ "First"
  end

  test "a message with no answer is never sent again by itself, only by a person", ctx do
    answer_with(ctx.chat, :silent)
    ask(ctx, "First")
    drain()
    answer_with(ctx.chat, :ok)
    later(ctx)
    assert [%{state: :uncertain} = delivery] = deliveries(ctx.chat)
    assert said(ctx) == ["First"]
    assert [{"channel_uncertain", :warn, _line}] = logged(ctx)

    assert {:ok, %{state: :queued}} = Scope.update(delivery, :again, %{}, ctx.admin)
    drain()
    assert states(ctx) == [:sent]
    assert said(ctx) == ["First", "First"]
    [sent] = deliveries(ctx.chat)
    assert {:error, %Ash.Error.Invalid{}} = Scope.update(sent, :again, %{}, ctx.admin)
  end

  test "a send whose server stopped is not sent again", ctx do
    ask(ctx, "First")
    [delivery] = deliveries(ctx.chat)
    query = from(row in ChannelDelivery, where: row.id == ^delivery.id)
    old = DateTime.add(DateTime.utc_now(), -6, :minute)
    MishkaAutomation.Repo.update_all(query, set: [state: "sending", updated_at: old])

    AshOban.schedule(ChannelDelivery, :lost)
    drain()
    assert [%{state: :uncertain, note: "The server stopped" <> _}] = deliveries(ctx.chat)
    assert said(ctx) == []
  end

  test "a long message that stopped in the middle goes on with its next part", ctx do
    long = String.duplicate("a", 1_000) <> "b"
    ask(ctx, long, "long")
    [delivery] = deliveries(ctx.chat)

    query = from(row in ChannelDelivery, where: row.id == ^delivery.id)
    MishkaAutomation.Repo.update_all(query, set: [message_ids: ["m1"]])
    drain()
    assert said(ctx) == ["b"]
    assert [%{message_ids: ["m1", _second]}] = deliveries(ctx.chat)
  end

  test "an account the chat does not know any more is failing, and sends once it is on again",
       ctx do
    answer_with(ctx.chat, :denied)
    ask(ctx, "First")
    drain()
    later(ctx)
    assert %{state: :connected, refusals: 2} = read(ctx.chat).account

    later(ctx)

    assert %{state: :failing, failure: "The practice chat does not know" <> _} =
             read(ctx.chat).account

    assert [{"channel_failing", :error, _line}] = logged(ctx)

    # Turned on again, it waits for no time any more.
    answer_with(ctx.chat, :ok)

    assert %{state: :connected, refusals: 0, failure: nil} =
             (ctx.chat |> read() |> step(:resume, ctx.admin)).account

    drain(scheduled: DateTime.utc_now())
    assert said(ctx) == ["First"]
  end

  test "a paused account and a paused room keep what the site says until they go on", ctx do
    paused = step(ctx.chat, :pause, ctx.admin)
    ask(ctx, "First")
    drain()
    assert states(ctx) == [:queued]
    step(paused, :resume, ctx.admin)
    drain()
    assert said(ctx) == ["First"]

    {:ok, held} = Scope.update(ctx.room, :arrange, %{paused: true}, ctx.admin)
    ask(ctx, "Second")
    say(ctx.chat, "Hi")
    drain()
    assert states(ctx) == [:sent, :queued]
    assert %{state: :waiting, text: "Hi"} = ctx.chat |> events() |> List.last()

    {:ok, _on} = Scope.update(held, :arrange, %{paused: false}, ctx.admin)
    drain()
    assert states(ctx) == [:sent, :sent]
    assert %{state: :told} = ctx.chat |> events() |> List.last()
  end

  test "a room of another site, and one the account was taken out of, take nothing", ctx do
    message = %{text: "Hi"}
    other = Ash.UUID.generate()
    assert {:error, sentence} = Channels.deliver(other, ctx.room.id, message, "a")
    assert sentence == "This site has no such chat room."
    assert {:error, ^sentence} = Channels.deliver(ctx.site.id, "not an id", message, "a")

    MishkaAutomation.Channels.Practice.World.move(ctx.chat.token, :removed, room(), person())
    drain()
    assert {:error, out} = Channels.deliver(ctx.site.id, ctx.room.id, message, "a")
    assert out == "The chat account is not in this room any more."
    assert deliveries(ctx.chat) == []
  end
end
