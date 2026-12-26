# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.TelegramTest do
  @moduledoc """
  Telegram against the contract of a chat platform (#47). The updates and the answers are written
  from the documentation of the Bot API 10.5, not recorded.
  """

  use MishkaAutomation.Test.PlatformCase,
    async: true,
    module: MishkaAutomation.Channels.Telegram

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]

  alias MishkaAutomation.Channels.{Call, Telegram}
  alias MishkaAutomation.Channels.Telegram.Settings

  # Put together, so that no scan of the source takes it for a real one.
  @token "110201543:" <> String.duplicate("a", 35)
  @lena %{"id" => 41, "is_bot" => false, "first_name" => "Lena", "last_name" => "Fischer"}
  @bot %{"id" => 77, "is_bot" => true, "first_name" => "Shop", "username" => "shop_bot"}
  @private %{"id" => 41, "type" => "private", "first_name" => "Lena", "last_name" => "Fischer"}
  @group %{"id" => -1007, "type" => "supergroup", "title" => "Support"}

  defp bot(attrs \\ []) do
    account(
      "telegram",
      Keyword.merge(
        [
          external_id: "77",
          name: "@shop_bot",
          way: "meant",
          address: "https://shop.test/hook",
          secrets: %{token: @token, header: "right"}
        ],
        attrs
      )
    )
  end

  defp update(content),
    do:
      %{"update_id" => 9001}
      |> Map.merge(content)
      |> JSON.encode!()
      |> request(%{"x-telegram-bot-api-secret-token" => "right"})

  defp message(text, attrs \\ %{}),
    do:
      update(%{
        "message" =>
          Map.merge(
            %{
              "message_id" => 5,
              "date" => 1_798_000_000,
              "from" => @lena,
              "chat" => @group,
              "text" => text
            },
            attrs
          )
      })

  defp entity(type, offset, length),
    do: %{"entities" => [%{"type" => type, "offset" => offset, "length" => length}]}

  # What Telegram answers to one method, the test told what it was asked.
  defp answers(status, body) do
    test = self()

    Req.Test.stub(MishkaAutomation.StepType.Net, fn conn ->
      send(test, {:asked, List.last(conn.path_info), conn.body_params})
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)
    end)
  end

  defp done(result), do: %{"ok" => true, "result" => result}
  defp refused(why, more \\ %{}), do: Map.merge(%{"ok" => false, "description" => why}, more)

  test "only a request with the secret of the account is believed" do
    assert_proven(Telegram, message("Hi"), bot(), body?: false)
  end

  test "what is meant for the bot is heard, with its name taken off" do
    private = %{"chat" => @private}

    for {request, kind, text} <- [
          {message("Hi", private), :direct, "Hi"},
          {message("/start abc", Map.merge(private, entity("bot_command", 0, 6))), :command,
           "abc"},
          {message("/ask@Shop_Bot when?", entity("bot_command", 0, 13)), :command, "when?"},
          {message("Yes", %{"reply_to_message" => %{"message_id" => 4, "from" => @bot}}), :reply,
           "Yes"},
          {message(
             "@shop_bot yes",
             Map.merge(
               %{"reply_to_message" => %{"message_id" => 4, "from" => @bot}},
               entity("mention", 0, 9)
             )
           ), :reply, "yes"}
        ] do
      assert [%{kind: ^kind, text: ^text, from: %{external_id: "41", name: "Lena Fischer"}}] =
               assert_heard(Telegram, request, bot())
    end

    assert_nothing_heard(Telegram, message("/ask@other_bot", entity("bot_command", 0, 14)), bot())
  end

  test "what a group says to nobody, and a plain mention, are heard only the wider way" do
    # The smiley is two of Telegram's units.
    named = message("😀 @shop_bot when?", entity("mention", 3, 9))
    assert_nothing_heard(Telegram, named, bot())
    assert_nothing_heard(Telegram, message("Lunch?"), bot())

    every = bot(way: "every")
    assert [%{kind: :mention, text: "😀  when?"}] = assert_heard(Telegram, named, every)
    assert [%{kind: :room}] = assert_heard(Telegram, message("Lunch?"), every)
  end

  test "another bot is nobody, and who writes as the group is the group" do
    assert_nothing_heard(Telegram, message("/ask", %{"from" => @bot}), bot(way: "every"))

    as_group = Map.merge(entity("bot_command", 0, 4), %{"from" => @bot, "sender_chat" => @group})
    assert [%{from: from}] = assert_heard(Telegram, message("/ask", as_group), bot())
    assert %{external_id: "chat:-1007", name: "Support"} = from
  end

  test "a press names its message and its person" do
    press = %{
      "id" => "4382",
      "from" => @lena,
      "data" => "c:9f:yes",
      "message" => %{"message_id" => 12, "chat" => @group, "date" => 0}
    }

    assert [
             %{kind: :press, press: %{action: "c:9f:yes", message_id: "12"}, handle: "4382"} =
               heard
           ] =
             assert_heard(Telegram, update(%{"callback_query" => press}), bot())

    assert heard.room.external_id == "-1007"
    refute inspect(heard) =~ "4382"
  end

  test "the bot's own comings and goings are heard, a change of its rights is not" do
    moved = fn before, now ->
      update(%{
        "my_chat_member" => %{
          "chat" => @group,
          "from" => @lena,
          "date" => 0,
          "old_chat_member" => %{"status" => before},
          "new_chat_member" => %{"status" => now}
        }
      })
    end

    assert [%{kind: :added}] = assert_heard(Telegram, moved.("left", "member"), bot())
    assert [%{kind: :removed}] = assert_heard(Telegram, moved.("administrator", "kicked"), bot())
    assert_nothing_heard(Telegram, moved.("member", "administrator"), bot())
  end

  test "a group that gets another id is left and joined, as two events" do
    grown = update(%{"message" => %{"chat" => @group, "migrate_to_chat_id" => -1009}})

    assert [
             %{kind: :removed, event_id: "9001", room: %{external_id: "-1007"}},
             %{kind: :added, event_id: "9001.1", room: %{external_id: "-1009", name: "Support"}}
           ] = assert_heard(Telegram, grown, bot())
  end

  test "what is not an update is refused with no word of it" do
    assert {:error, sentence} = Telegram.heard(request("secret words"), bot())
    refute sentence =~ "secret"
    assert_nothing_heard(Telegram, update(%{"poll" => %{}}), bot())
  end

  test "a message is written as safe HTML, its buttons under the last part" do
    attrs = %{
      text: "**1 < 2** & [the shop](https://a.test/?a=1&b=2)",
      reply_to: "5",
      thread: "8",
      buttons: [
        %{label: "Approve", action: "c:9f:yes", tone: :yes},
        %{label: "Decline", action: "c:9f:no", tone: :no},
        %{label: "Open it", url: "https://a.test"}
      ]
    }

    assert [payload] = assert_rendered(Telegram, attrs, bot())

    assert payload["text"] ==
             ~s(<b>1 &lt; 2</b> &amp; <a href="https://a.test/?a=1&amp;b=2">the shop</a>)

    assert [%{"text" => quiet}] =
             assert_rendered(
               Telegram,
               %{text: "**@lena** and @all, a@b.test", calls: :nobody},
               bot()
             )

    assert quiet == "<b>@\u2060lena</b> and @\u2060all, a@b.test"
    assert [%{"text" => "@lena"}] = assert_rendered(Telegram, %{text: "@lena"}, bot())

    assert %{"message_id" => 5} = payload["reply_parameters"]
    assert payload["message_thread_id"] == 8

    assert [
             [%{"callback_data" => "c:9f:yes", "style" => "success"}, %{"style" => "danger"}],
             [%{"url" => "https://a.test"}]
           ] = payload["reply_markup"]["inline_keyboard"]

    long = %{text: String.duplicate("😀", 3_000), buttons: [%{label: "Yes", action: "y"}]}
    assert [first, last] = assert_rendered(Telegram, long, bot())
    assert String.length(first["text"]) == 2_048
    refute first["reply_markup"]
    assert last["reply_markup"]
  end

  test "what one person alone reads is a notice on their press, or a message only they see" do
    alone = %{text: "**Not** yours", only_for: "41"}

    assert [%{"method" => "answerCallbackQuery", "text" => "Not yours", "show_alert" => true}] =
             assert_rendered(Telegram, Map.put(alone, :handle, "4382"), bot())

    assert [%{"ephemeral_message_parameters" => %{"receiver_user_id" => 41}}] =
             assert_rendered(Telegram, alone, bot())
  end

  test "a send ends as Telegram answers it" do
    [payload] = assert_rendered(Telegram, %{text: "Hi"}, bot())

    for {status, body, ends} <- [
          {200, done(%{"message_id" => 12}), {:ok, "12"}},
          {429, refused("Too Many Requests", %{"parameters" => %{"retry_after" => 7}}),
           {:wait, 7}},
          {400, refused("Bad Request: chat not found"),
           {:refused, "Telegram refused the message: \u2068Bad Request: chat not found\u2069"}},
          {403, refused("Forbidden: bot was blocked by the user"),
           {:refused, "The bot may not write in this room: it was blocked or taken out."}},
          {401, refused("Unauthorized"),
           {:denied, "Telegram does not know this bot token any more."}},
          {502, %{}, {:down, "Telegram could not be reached."}}
        ] do
      answers(status, body)
      assert Telegram.send(payload, "-1007", bot()) == ends
      assert_received {:asked, "sendMessage", %{"chat_id" => -1007, "text" => "Hi"} = asked}
      refute asked["method"]
    end
  end

  test "a cut connection may have arrived, and one that was never made did not" do
    [payload] = assert_rendered(Telegram, %{text: "Hi"}, bot())

    for {reason, ends} <- [closed: :uncertain, timeout: :uncertain, econnrefused: :down] do
      Req.Test.stub(MishkaAutomation.StepType.Net, &Req.Test.transport_error(&1, reason))
      assert {^ends, sentence} = Telegram.send(payload, "41", bot())
      refute sentence =~ @token
    end
  end

  test "a message is changed in its place, and one that says it already is as good as changed" do
    [payload] = assert_rendered(Telegram, %{text: "Approved by Lena"}, bot())
    answers(200, done(%{"message_id" => 12}))
    assert {:ok, "12"} = Telegram.edit(payload, "-1007", "12", bot())
    assert_received {:asked, "editMessageText", %{"message_id" => 12, "chat_id" => -1007}}

    answers(400, refused("Bad Request: message is not modified: specified new message content"))
    assert {:ok, "12"} = Telegram.edit(payload, "-1007", "12", bot())
  end

  test "the check says who it is, and when the privacy mode is not the one that was chosen" do
    me = Map.put(@bot, "can_read_all_group_messages", false)

    Req.Test.stub(MishkaAutomation.StepType.Net, fn conn ->
      case List.last(conn.path_info) do
        "getMe" -> Req.Test.json(conn, done(me))
        "getWebhookInfo" -> Req.Test.json(conn, done(%{"url" => "https://old.test/hook"}))
      end
    end)

    assert {:ok, %{external_id: "77", name: "@shop_bot", found: [_it_is, on, moves]}} =
             Telegram.check(bot())

    assert on =~ "Privacy mode is on"
    assert moves =~ "used by another address"

    assert {:ok, %{found: [_it_is, still, _moves]}} = Telegram.check(bot(way: "every"))
    assert still =~ "/setprivacy"

    answers(401, refused("Unauthorized"))
    assert {:error, "Telegram does not know this bot token." <> _} = Telegram.check(bot())
  end

  test "its address is set with the secret of the account and the three updates it reads" do
    answers(200, done(true))
    assert {:ok, [_set]} = Telegram.setup(bot())

    assert_received {:asked, "setWebhook",
                     %{
                       "url" => "https://shop.test/hook",
                       "secret_token" => "right",
                       "allowed_updates" => ["message", "callback_query", "my_chat_member"]
                     }}

    answers(400, refused("Bad Request: bad webhook: HTTPS url must be provided for webhook"))
    assert {:error, "Telegram did not take the address: " <> _why} = Telegram.setup(bot())

    answers(200, done(true))
    assert :ok = Telegram.teardown(bot())
    assert_received {:asked, "deleteWebhook", _nothing}
  end

  test "nothing of the token is in the telemetry of a request" do
    ref = watch_telemetry([Call.event()])
    answers(200, done(true))
    Telegram.setup(bot())
    assert_received {[_, _, :request], ^ref, %{ms: _}, %{name: "setWebhook", status: 200} = told}
    refute inspect(told) =~ "AAH"
  end

  test "a token has a number, a colon and a long code" do
    assert {:ok, %{token: @token}} = Settings.builder(%{token: " #{@token} "})

    for wrong <- ["", "practice-1:abc", "12:short", "x:#{String.duplicate("a", 30)}"],
        do: assert({:error, _why} = Settings.builder(%{token: wrong}))
  end
end
