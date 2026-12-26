# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.SlackTest do
  @moduledoc """
  Slack against the contract of a chat platform (#49). The requests and the answers are written from
  Slack's documentation, not recorded.
  """

  use MishkaAutomation.Test.PlatformCase,
    async: true,
    module: MishkaAutomation.Channels.Slack

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]

  alias MishkaAutomation.Channels.{Call, Practice, Slack}
  alias MishkaAutomation.Channels.Slack.{Event, Settings}

  # Put together, so that no scan of the source takes them for real ones.
  @token Enum.join(["xoxb", "17653672481", String.duplicate("a", 24)], "-")
  @signing String.duplicate("8f74", 8)
  @now ~U[2026-12-26 09:00:00Z]
  @needed "app_mentions:read,channels:read,chat:write,groups:read,im:history,users:read"

  defp app(attrs \\ []) do
    account(
      "slack",
      Keyword.merge(
        [
          external_id: "UBOT",
          name: "mishka (Shop)",
          address: "https://shop.test/hook",
          secrets: %{token: @token, signing: @signing}
        ],
        attrs
      )
    )
  end

  defp signed(body, at \\ @now),
    do: request(body, Practice.Slack.signed(body, @signing, at), @now)

  defp event(event, more \\ %{}) do
    %{
      "type" => "event_callback",
      "event_id" => "Ev1",
      "authorizations" => [%{"user_id" => "UBOT"}],
      "event" => event
    }
    |> Map.merge(more)
    |> JSON.encode!()
    |> signed()
  end

  defp mention(text, attrs \\ %{}) do
    %{
      "type" => "app_mention",
      "user" => "U41",
      "text" => text,
      "ts" => "1798275600.000100",
      "channel" => "C7"
    }
    |> Map.merge(attrs)
    |> event()
  end

  defp direct(text, attrs \\ %{}) do
    %{
      "type" => "message",
      "channel_type" => "im",
      "user" => "U41",
      "text" => text,
      "ts" => "1798275600.000100",
      "channel" => "D41"
    }
    |> Map.merge(attrs)
    |> event()
  end

  defp press(attrs) do
    payload =
      Map.merge(
        %{
          "type" => "block_actions",
          "user" => %{"id" => "U41"},
          "container" => %{"message_ts" => "1798275600.0002", "channel_id" => "C7"},
          "channel" => %{"id" => "C7", "name" => "general"},
          "actions" => [
            %{"type" => "button", "value" => "c:9f:yes", "action_ts" => "1798275601.5"}
          ]
        },
        attrs
      )

    signed("payload=" <> URI.encode_www_form(JSON.encode!(payload)))
  end

  # What Slack answers to one method, the test told what it was asked.
  defp answers(status, body, headers \\ []) do
    test = self()

    Req.Test.stub(MishkaAutomation.StepType.Net, fn conn ->
      send(
        test,
        {:asked, List.last(conn.path_info), conn.body_params,
         Plug.Conn.get_req_header(conn, "authorization")}
      )

      conn
      |> Plug.Conn.merge_resp_headers(headers)
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(body)
    end)
  end

  defp refused(why), do: %{"ok" => false, "error" => why}

  test "only a request that was signed with the app's secret is believed, and only a fresh one" do
    assert_proven(Slack, mention("<@UBOT> Hi"), app())
    assert_proven(Slack, press(%{}), app())

    body = "{}"
    assert Slack.verify(signed(body, ~U[2026-12-26 08:54:59Z]), app()) == {:error, :old}
    assert Slack.verify(signed(body, ~U[2026-12-26 09:05:01Z]), app()) == {:error, :old}
    assert Slack.verify(signed(body, ~U[2026-12-26 08:55:00Z]), app()) == :ok

    # A right mac under another version is not Slack's.
    %{headers: headers} = mine = signed(body)
    "v0=" <> hex = headers["x-slack-signature"]
    other = %{mine | headers: Map.put(headers, "x-slack-signature", hex)}
    assert Slack.verify(other, app()) == {:error, :unsigned}
  end

  test "the test of the address is answered with its own text" do
    body = JSON.encode!(%{"type" => "url_verification", "challenge" => "3eZbrw1a"})
    assert Slack.handshake(signed(body), app()) == {:reply, 200, "text/plain", "3eZbrw1a"}
    assert Slack.handshake(mention("<@UBOT> Hi"), app()) == :none
    assert Slack.handshake(press(%{}), app()) == :none
  end

  test "a mention is heard with the bot's name taken off, in the thread it begins or is in" do
    assert [heard] = assert_heard(Slack, mention("<@UBOT> when do you open?"), app())

    assert %{
             kind: :mention,
             text: "when do you open?",
             event_id: "Ev1",
             message_id: "1798275600.000100",
             from: %{external_id: "U41", name: nil},
             room: %{external_id: "C7", kind: :group, thread: "1798275600.000100"}
           } = heard

    assert heard.at == ~U[2026-12-26 09:00:00Z]

    in_thread = mention("Hey <@UBOT>", %{"thread_ts" => "1798270000.0001"})
    assert [%{room: %{thread: "1798270000.0001"}}] = assert_heard(Slack, in_thread, app())
  end

  test "a direct message is heard, in no thread unless it is written in one" do
    assert [%{kind: :direct, text: "Hi", room: %{external_id: "D41", kind: :direct, thread: nil}}] =
             assert_heard(Slack, direct("Hi"), app())

    assert [%{room: %{thread: "1.2"}}] =
             assert_heard(Slack, direct("Hi", %{"thread_ts" => "1.2"}), app())
  end

  test "a slash after the bot's name is a command" do
    assert [%{kind: :command, command: "ask", text: "when?"}] =
             assert_heard(Slack, mention("<@UBOT> /ask when?"), app())

    assert [%{kind: :command, command: "help", text: ""}] =
             assert_heard(Slack, mention("<@UBOT> /help"), app())

    assert [%{kind: :mention}] = assert_heard(Slack, mention("<@UBOT> /2 or more"), app())
  end

  test "its own words, another bot, a changed message and another workspace are nothing" do
    for request <- [
          direct("Hi", %{"user" => "UBOT"}),
          direct("Hi", %{"bot_id" => "B1"}),
          direct("Hi", %{"subtype" => "message_changed"}),
          direct(nil),
          mention("<@UBOT>"),
          mention("<@UBOT> Hi", %{"bot_id" => "B1"}),
          event(%{"type" => "member_joined_channel", "user" => "U41", "channel" => "C7"}),
          event(%{"type" => "reaction_added"}),
          event(
            %{
              "type" => "app_mention",
              "user" => "U41",
              "text" => "Hi",
              "ts" => "1.2",
              "channel" => "C7"
            },
            %{"authorizations" => [%{"user_id" => "UANOTHER"}]}
          ),
          signed(JSON.encode!(%{"type" => "app_rate_limited"}))
        ],
        do: assert_nothing_heard(Slack, request, app())
  end

  test "a press names its message and its person, and a button that opens a page is none" do
    assert [
             %{
               kind: :press,
               press: %{action: "c:9f:yes", message_id: "1798275600.0002"},
               from: %{external_id: "U41"},
               room: %{external_id: "C7", name: "#general", kind: :group}
             } = heard
           ] = assert_heard(Slack, press(%{}), app())

    # Pressed again it is another press; the same request again is not.
    again = press(%{"actions" => [%{"value" => "c:9f:yes", "action_ts" => "1798275609.5"}]})
    assert [%{event_id: other}] = assert_heard(Slack, again, app())
    assert other != heard.event_id
    assert [%{event_id: same}] = assert_heard(Slack, press(%{}), app())
    assert same == heard.event_id

    opens = press(%{"actions" => [%{"type" => "button", "action_ts" => "1.5"}]})
    assert_nothing_heard(Slack, opens, app())
  end

  test "the bot's own comings and goings are heard" do
    joined = %{
      "type" => "member_joined_channel",
      "user" => "UBOT",
      "channel" => "C7",
      "inviter" => "U41"
    }

    assert [%{kind: :added, from: %{external_id: "U41"}}] =
             assert_heard(Slack, event(joined), app())

    for left <- ~w(channel_left group_left),
        do:
          assert(
            [%{kind: :removed, room: %{external_id: "C7"}}] =
              assert_heard(Slack, event(%{"type" => left, "channel" => "C7"}), app())
          )
  end

  test "what is no request of Slack is refused with no word of it" do
    for body <- ["secret words", "payload=secret", "[1]"] do
      assert {:error, sentence} = Slack.heard(request(body), app())
      refute sentence =~ "secret"
    end
  end

  test "a text is read as a person reads it in Slack" do
    for {sent, read} <- [
          {"a &lt;b&gt; &amp;amp; c", "a <b> &amp; c"},
          {"see <https://a.test/x|the page>", "see the page (https://a.test/x)"},
          {"<https://a.test/>", "https://a.test/"},
          {"<https://a.test|a.test>", "https://a.test"},
          {"<mailto:lena@a.test|lena@a.test>", "lena@a.test"},
          {"<#C1|general> <@U2> <!here> <!subteam^S1|@desk>", "#general @U2 @here @desk"}
        ],
        do: assert(Event.words(sent) == read)
  end

  test "a message is written so that no text calls a channel, its buttons in the last part" do
    attrs = %{
      text: "**1 < 2** & <!channel> [the shop](https://a.test/?a=1&b=2)",
      buttons: [
        %{label: "Approve", action: "c:9f:yes", tone: :yes},
        %{label: "Decline", action: "c:9f:no", tone: :no},
        %{label: "Open it", url: "https://a.test"}
      ]
    }

    assert [payload] = assert_rendered(Slack, attrs, app())

    written = "*1 &lt; 2* &amp; &lt;!channel&gt; <https://a.test/?a=1&amp;b=2|the shop>"
    assert %{"text" => ^written, "unfurl_links" => false} = payload

    assert [
             %{
               "type" => "section",
               "text" => %{"type" => "mrkdwn", "text" => ^written, "verbatim" => true}
             },
             %{
               "type" => "actions",
               "elements" => [
                 %{"action_id" => "b0", "value" => "c:9f:yes", "style" => "primary"},
                 %{"action_id" => "b1", "style" => "danger"},
                 %{"action_id" => "b2", "url" => "https://a.test"} = opens
               ]
             }
           ] = payload["blocks"]

    refute is_map_key(opens, "value")
    refute is_map_key(opens, "style")
  end

  test "a long text goes in parts that Slack takes, however many of its letters are written longer" do
    assert [_one, _two] =
             parts = assert_rendered(Slack, %{text: String.duplicate("Tom & Jerry ", 350)}, app())

    for part <- parts, do: assert(String.length(part["text"]) <= 4_000)

    link = "[page](https://a.test/#{String.duplicate("x", 1_800)}) "
    long = %{text: String.duplicate(link, 2), buttons: [%{label: "Yes", action: "y"}]}
    assert [%{"blocks" => blocks}] = assert_rendered(Slack, long, app())
    texts = for %{"type" => "section", "text" => %{"text" => text}} <- blocks, do: text
    assert [_first, _second] = texts
    for text <- texts, do: assert(String.length(text) <= 3_000)
  end

  test "an answer goes in the thread that asked" do
    assert [%{"thread_ts" => "1.1"}] =
             assert_rendered(Slack, %{text: "Hi", thread: "1.1", reply_to: "1.9"}, app())

    assert [%{"thread_ts" => "1.9"}] =
             assert_rendered(Slack, %{text: "Hi", reply_to: "1.9"}, app())

    assert [payload] = assert_rendered(Slack, %{text: "Hi"}, app())
    refute is_map_key(payload, "thread_ts")
  end

  test "what one person alone reads is ephemeral, and never hidden in a thread nobody answered" do
    alone = %{text: "Not yours", only_for: "U41", reply_to: "1.9"}

    assert [%{"method" => "chat.postEphemeral", "user" => "U41"} = payload] =
             assert_rendered(Slack, Map.put(alone, :thread, "1.9"), app())

    refute is_map_key(payload, "thread_ts")

    assert [%{"thread_ts" => "1.1"} = in_thread] =
             assert_rendered(Slack, Map.put(alone, :thread, "1.1"), app())

    answers(200, %{"ok" => true, "message_ts" => "1.8"})
    assert Slack.send(in_thread, "C7", app()) == {:ok, "1.8"}
    assert_received {:asked, "chat.postEphemeral", %{"user" => "U41", "channel" => "C7"}, _token}

    # In a direct message nobody else reads it, and it should stay.
    answers(200, %{"ok" => true, "ts" => "1.7"})
    assert Slack.send(payload, "D41", app()) == {:ok, "1.7"}
    assert_received {:asked, "chat.postMessage", asked, _token}
    refute is_map_key(asked, "user")
  end

  test "a send ends as Slack answers it" do
    [payload] = assert_rendered(Slack, %{text: "Hi"}, app())

    for {status, body, headers, ends} <- [
          {200, %{"ok" => true, "ts" => "1.2"}, [], {:ok, "1.2"}},
          {429, refused("ratelimited"), [{"retry-after", "7"}], {:wait, 7}},
          {200, refused("ratelimited"), [], {:wait, 5}},
          {503, %{}, [], {:down, "Slack could not be reached."}},
          {200, refused("service_unavailable"), [], {:down, "Slack could not be reached."}},
          {200, refused("internal_error"), [],
           {:uncertain, "Slack did not answer, so it may have arrived."}},
          {200, refused("token_revoked"), [],
           {:denied, "Slack does not know this bot token any more."}},
          {200, refused("missing_scope"), [],
           {:denied, "The app may not write in Slack any more: \u2068missing_scope\u2069"}},
          {200, refused("not_in_channel"), [],
           {:refused, "The bot is not in this room, or the room is gone. Invite it again."}},
          {200, refused("is_archived"), [], {:refused, "This channel is archived in Slack."}},
          {200, refused("invalid_blocks"), [],
           {:refused, "Slack refused the message: \u2068invalid_blocks\u2069"}}
        ] do
      answers(status, body, headers)
      assert Slack.send(payload, "C7", app()) == ends

      assert_received {:asked, "chat.postMessage", %{"channel" => "C7", "text" => "Hi"} = asked,
                       ["Bearer " <> @token]}

      refute inspect(asked) =~ @token
    end
  end

  test "a cut connection may have arrived, and one that was never made did not" do
    [payload] = assert_rendered(Slack, %{text: "Hi"}, app())

    for {reason, ends} <- [closed: :uncertain, timeout: :uncertain, econnrefused: :down] do
      Req.Test.stub(MishkaAutomation.StepType.Net, &Req.Test.transport_error(&1, reason))
      assert {^ends, sentence} = Slack.send(payload, "C7", app())
      refute sentence =~ @token
    end

    assert {:denied, _why} = Slack.send(payload, "C7", app(secrets: %{}))
  end

  test "a changed message loses the buttons its new words do not have" do
    [payload] = assert_rendered(Slack, %{text: "Approved by Lena"}, app())
    answers(200, %{"ok" => true, "ts" => "1.2"})
    assert {:ok, "1.2"} = Slack.edit(payload, "C7", "1.2", app())

    assert_received {:asked, "chat.update",
                     %{"ts" => "1.2", "blocks" => [], "text" => "Approved by Lena"}, _token}
  end

  test "the check says which app it is and what more it may do, and refuses one that lacks a scope" do
    who = %{"ok" => true, "user_id" => "UBOT", "user" => "mishka", "team" => "Shop"}

    for {scopes, said} <- [
          {@needed, "It has the \u20686\u2069 scopes it needs and no more"},
          {@needed <> ",files:read", "It has more scopes than it needs: \u2068files:read\u2069"},
          {@needed <> ",channels:history",
           "It may read every message of a channel: \u2068channels:history\u2069. We never ask for that. Take it out of the app and install it again."}
        ] do
      answers(200, who, [{"x-oauth-scopes", scopes}])

      assert {:ok, %{external_id: "UBOT", name: "mishka (Shop)", found: [it_is, ^said]}} =
               Slack.check(app())

      assert it_is =~ "mishka"
    end

    answers(200, who)
    assert {:ok, %{found: [_it_is]}} = Slack.check(app())

    answers(200, who, [{"x-oauth-scopes", "chat:write"}])
    assert {:error, "The app may not do all it needs." <> _missing} = Slack.check(app())

    answers(200, refused("invalid_auth"))
    assert {:error, "Slack does not know this bot token." <> _more} = Slack.check(app())

    answers(500, %{})
    assert {:error, "Slack did not answer." <> _nothing_saved} = Slack.check(app())
  end

  test "a room and a person are named by Slack, from a form, since it reads nothing else there" do
    answers(200, %{"ok" => true, "channel" => %{"name" => "general"}})
    assert Slack.named({:room, "C7"}, app()) == {:ok, "#general"}
    assert_received {:asked, "conversations.info", %{"channel" => "C7"}, _token}

    profile = %{"profile" => %{"display_name" => ""}, "real_name" => "Lena Fischer"}
    answers(200, %{"ok" => true, "user" => profile})
    assert Slack.named({:person, "U41"}, app()) == {:ok, "Lena Fischer"}
    assert_received {:asked, "users.info", %{"user" => "U41"}, _token}

    answers(200, refused("user_not_found"))
    assert Slack.named({:person, "U41"}, app()) == :unknown
  end

  test "its manifest calls the account's address and asks for nothing that reads a channel" do
    manifest = "https://shop.test/hook" |> Slack.manifest() |> JSON.decode!()
    assert %{"scopes" => %{"bot" => scopes}} = manifest["oauth_config"]
    refute Enum.any?(scopes, &(&1 in ~w(channels:history groups:history mpim:history)))
    assert Enum.sort(scopes) == String.split(@needed, ",")

    assert %{
             "event_subscriptions" => %{
               "request_url" => "https://shop.test/hook",
               "bot_events" => events
             },
             "interactivity" => %{
               "is_enabled" => true,
               "request_url" => "https://shop.test/hook"
             },
             "socket_mode_enabled" => false
           } = manifest["settings"]

    assert "app_mention" in events and "message.im" in events
    refute "message.channels" in events

    {:ok, guide} = Slack.guide(app())
    assert hd(guide.steps).code == Slack.manifest("https://shop.test/hook")
    refute inspect(guide) =~ @token
  end

  test "nothing of the token is in the telemetry of a request" do
    ref = watch_telemetry([Call.event()])
    answers(200, %{"ok" => true, "ts" => "1.2"})
    [payload] = assert_rendered(Slack, %{text: "Hi"}, app())
    Slack.send(payload, "C7", app())

    assert_received {[_, _, :request], ^ref, %{ms: _},
                     %{name: "chat.postMessage", status: 200} = told}

    refute inspect(told) =~ "xoxb"
  end

  test "a bot token and a signing secret look like one" do
    assert {:ok, %{token: @token, signing: @signing}} =
             Settings.builder(%{token: " #{@token} ", signing: " #{@signing} "})

    person = String.replace_prefix(@token, "xoxb", "xoxp")

    for {token, signing} <- [
          {person, @signing},
          {"xoxb-short", @signing},
          {"", @signing},
          {@token, "short"},
          {@token, ""},
          {@token, String.upcase(@signing)}
        ],
        do: assert({:error, _why} = Settings.builder(%{token: token, signing: signing}))

    assert {:error, errors} = Settings.builder(%{token: person, signing: @signing})
    assert inspect(errors) =~ "belongs to a person"
  end

  test "a person links with the code alone" do
    assert %{text: text, url: nil} = Slack.link_hint("CODE", app())
    assert text =~ "@mishka" and text =~ "CODE"
    refute text =~ "/link"
  end
end
