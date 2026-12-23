# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.PracticeTest do
  @moduledoc "The practice chat against the contract of a chat platform (#48)."

  use MishkaAutomation.Test.PlatformCase,
    async: true,
    module: MishkaAutomation.Channels.Practice

  alias MishkaAutomation.Channels.Practice
  alias MishkaAutomation.Channels.Practice.World

  @at ~U[2026-12-23 09:00:00Z]
  @lena %{id: "41", name: "Lena Fischer"}
  @private %{id: "p41", name: "Lena Fischer", kind: :direct}
  @group %{id: "g7", name: "Support chat", kind: :group}

  setup do
    token = World.make_bot("Shop helper")

    %{
      token: token,
      account: account("practice", way: "meant", secrets: %{token: token, signing: "right"})
    }
  end

  defp sent({event, :nowhere}, at \\ @at) do
    body = JSON.encode!(event)
    request(body, Practice.signed(body, "right", at), @at)
  end

  test "only its own request is believed, and only while it is new", ctx do
    said = World.say(ctx.token, @private, @lena, "Hi")
    assert_proven(Practice, sent(said), ctx.account)
    assert Practice.verify(sent(said, DateTime.add(@at, -301)), ctx.account) == {:error, :old}
  end

  test "what is meant for the bot is heard, each in its own kind", ctx do
    for {room, text, opts, kind, heard} <- [
          {@private, "Hi", [], :direct, "Hi"},
          {@group, "@Shop helper when?", [], :mention, "when?"},
          {@group, "Yes", [reply_to: "m1"], :reply, "Yes"},
          {@group, "/order 12", [], :command, "12"}
        ] do
      said = World.say(ctx.token, room, @lena, text, opts)
      assert [%{kind: ^kind, text: ^heard}] = assert_heard(Practice, sent(said), ctx.account)
    end

    pressed = World.press(ctx.token, @private, @lena, "m1", "c:1:yes")
    assert [%{kind: :press, handle: handle}] = assert_heard(Practice, sent(pressed), ctx.account)
    assert byte_size(handle) > 0

    moved = World.move(ctx.token, :added, @group, @lena)
    assert [%{kind: :added}] = assert_heard(Practice, sent(moved), ctx.account)
  end

  test "what names nobody is heard only by an account that reads every message", ctx do
    said = World.say(ctx.token, @group, @lena, "Lunch?")
    assert_nothing_heard(Practice, sent(said), ctx.account)
    assert [%{kind: :room}] = assert_heard(Practice, sent(said), %{ctx.account | way: "every"})
  end

  test "a message is written in parts, its buttons under the last, and sent as the chat ends it",
       ctx do
    message = %{text: String.duplicate("a", 1_500), buttons: [%{label: "Yes", action: "c:1:yes"}]}
    [first, last] = assert_rendered(Practice, message, ctx.account)
    refute first["buttons"]
    assert [%{"label" => "Yes", "action" => "c:1:yes"}] = last["buttons"]

    assert {:refused, _sentence} = Practice.send(last, @private.id, ctx.account)
    World.say(ctx.token, @private, @lena, "Hi")
    assert {:ok, id} = Practice.send(last, @private.id, ctx.account)
    assert {:ok, ^id} = Practice.edit(first, @private.id, id, ctx.account)

    for {answers, ends} <- [
          {{:wait, 7}, {:wait, 7}},
          {:down, {:down, "The practice chat is down."}},
          {:silent, {:uncertain, "The practice chat did not answer, so it may have arrived."}}
        ] do
      :ok = World.answer_with(ctx.token, answers)
      assert Practice.send(first, @private.id, ctx.account) == ends
    end

    :ok = World.answer_with(ctx.token, :gone)
    assert {:refused, _sentence} = Practice.send(first, @private.id, ctx.account)
  end

  test "a bot is listed only for the site that made it" do
    [mine, theirs] = [Ash.UUID.generate(), Ash.UUID.generate()]
    token = World.make_bot("Desk", mine)
    assert [{^token, %{name: "Desk"}}] = World.bots(mine)
    assert World.bots(theirs) == []
  end
end
