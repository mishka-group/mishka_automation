# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.DiscordTest do
  @moduledoc """
  Discord against the contract of a chat platform (#50). The requests and the answers are written from
  Discord's documentation, not recorded.
  """

  use MishkaAutomation.Test.PlatformCase,
    async: true,
    module: MishkaAutomation.Channels.Discord

  alias MishkaAutomation.Channels.{Discord, Practice}
  alias MishkaAutomation.Channels.Discord.{Commands, Interaction, Settings}

  # Put together, so that no scan of the source takes it for a real one.
  @token Enum.join([String.duplicate("M", 26), "Gabcde", String.duplicate("x", 38)], ".")
  @application "1203948576102938475"
  @now ~U[2026-12-26 09:00:00Z]
  @interaction "aW50ZXJhY3Rpb24"

  # One key for the whole file: what is signed with it is Discord's own.
  {public, private} = :crypto.generate_key(:eddsa, :ed25519, String.duplicate("k", 32))
  @public Base.encode16(public, case: :lower)
  @private private

  defp app(attrs \\ []) do
    {:ok, settings} =
      Settings.builder(%{application: @application, public_key: @public, token: @token})

    account(
      "discord",
      Keyword.merge(
        [
          external_id: @application,
          name: "Mishka Shop",
          address: "https://shop.test/hook",
          settings: %{settings | token: nil},
          secrets: %{token: @token}
        ],
        attrs
      )
    )
  end

  defp signed(body, at \\ @now),
    do: request(body, Practice.Discord.signed(body, @private, at), @now)

  defp interaction(more) do
    %{
      "id" => "1454045107814400001",
      "application_id" => @application,
      "token" => @interaction,
      "guild_id" => "77",
      "channel" => %{"id" => "7", "type" => 0, "name" => "general"},
      "app_permissions" => to_string(Interaction.permissions()),
      "member" => %{
        "nick" => nil,
        "user" => %{"id" => "41", "username" => "lena", "global_name" => "Lena Fischer"}
      }
    }
    |> Map.merge(more)
    |> JSON.encode!()
    |> signed()
  end

  defp command(name, text, more \\ %{}) do
    data = %{
      "type" => 1,
      "name" => name,
      "options" => [%{"type" => 3, "name" => "text", "value" => text}]
    }

    interaction(Map.merge(%{"type" => 2, "data" => data}, more))
  end

  defp given(text, more \\ %{}) do
    message = %{"id" => "900", "content" => text, "author" => %{"username" => "omar"}}

    data = %{
      "type" => 3,
      "name" => Commands.give(),
      "target_id" => "900",
      "resolved" => %{"messages" => %{"900" => message}}
    }

    interaction(Map.merge(%{"type" => 2, "data" => data}, more))
  end

  defp press(more \\ %{}) do
    pressed = %{
      "type" => 3,
      "data" => %{"component_type" => 2, "custom_id" => "c:9f:yes"},
      "message" => %{"id" => "901"}
    }

    interaction(Map.merge(pressed, more))
  end

  defp said(request, account \\ app()) do
    assert {:reply, 200, "application/json", body} = Discord.answer(request, account)
    JSON.decode!(body)
  end

  # What Discord answers to one call, the test told what it was asked.
  defp answers(status, body, headers \\ []) do
    test = self()

    Req.Test.stub(MishkaAutomation.StepType.Net, fn conn ->
      send(test, {
        :asked,
        conn.method,
        conn.request_path,
        conn.body_params,
        Plug.Conn.get_req_header(conn, "authorization")
      })

      conn
      |> Plug.Conn.merge_resp_headers(headers)
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(body)
    end)
  end

  defp refused(code), do: %{"code" => code, "message" => "No"}

  test "only a request signed with the application's key is believed, and only a fresh one" do
    assert_proven(Discord, command("ask", "Hi"), app(), key: :public_key)
    assert_proven(Discord, press(), app(), key: :public_key)

    body = "{}"
    assert Discord.verify(signed(body, ~U[2026-12-26 08:54:59Z]), app()) == {:error, :old}
    assert Discord.verify(signed(body, ~U[2026-12-26 09:05:01Z]), app()) == {:error, :old}
    assert Discord.verify(signed(body, ~U[2026-12-26 08:55:00Z]), app()) == :ok

    # The time is signed too: an old request is not made fresh by writing another time on it.
    %{headers: headers} = old = signed(body, ~U[2026-12-26 08:00:00Z])
    now = @now |> DateTime.to_unix() |> to_string()
    fresh = %{old | headers: Map.put(headers, "x-signature-timestamp", now)}
    assert Discord.verify(fresh, app()) == {:error, :wrong}

    assert Discord.verify(signed(body), app(settings: nil)) == {:error, :wrong}
  end

  test "the test of the address is answered with a pong" do
    assert Discord.handshake(signed(~s({"type":1})), app()) ==
             {:reply, 200, "application/json", ~s({"type":1})}

    assert Discord.handshake(command("ask", "Hi"), app()) == :none
    assert Discord.handshake(press(), app()) == :none
  end

  test "/ask is heard in a channel and in the direct chat, and the room sees what was asked" do
    ask = command("ask", " when do *you* open?\n@everyone ")
    assert [heard] = assert_heard(Discord, ask, app())

    assert %{
             kind: :command,
             command: "ask",
             text: "when do *you* open?\n@everyone",
             alone?: false,
             event_id: "1454045107814400001",
             message_id: nil,
             from: %{external_id: "41", name: "Lena Fischer", bot?: false},
             room: %{external_id: "7", name: "#general", kind: :group, thread: nil}
           } = heard

    # When it happened is in the id Discord gave it.
    assert %{year: 2025} = heard.at

    assert %{"type" => 4, "data" => data} = said(ask)
    assert data["content"] == "> when do \\*you\\* open?\n> @everyone"
    assert data["allowed_mentions"] == %{"parse" => []}
    assert Bitwise.band(data["flags"], 64) == 0

    direct =
      command("ask", "Hi", %{
        "guild_id" => nil,
        "member" => nil,
        "app_permissions" => "0",
        "channel" => %{"id" => "88", "type" => 1},
        "user" => %{"id" => "41", "username" => "lena"}
      })

    assert [%{from: %{name: "lena"}, room: %{external_id: "88", kind: :direct, name: nil}}] =
             assert_heard(Discord, direct, app())
  end

  test "a name of the server goes before the others, and an announcement channel is a channel" do
    named =
      command("ask", "Hi", %{
        "member" => %{"nick" => "Lena from support", "user" => %{"id" => "41", "username" => "l"}},
        "channel" => %{"id" => "7", "type" => 5, "name" => "news"}
      })

    assert [%{from: %{name: "Lena from support"}, room: %{kind: :channel}}] =
             assert_heard(Discord, named, app())
  end

  test "a thread belongs to its channel, so the rules of the channel hold in it" do
    thread = %{"id" => "70", "type" => 11, "name" => "A thread", "parent_id" => "7"}
    may = to_string(Interaction.permissions())
    asked = command("ask", "Hi", %{"channel" => thread, "app_permissions" => may})

    assert [%{room: %{external_id: "7", thread: "70", name: nil, kind: :group}}] =
             assert_heard(Discord, asked, app())
  end

  test "a code is shown to nobody but its writer, also when it was typed after /ask" do
    code = String.duplicate("Ab3_", 8)

    link = command("link", code)
    assert [%{command: "link", text: ^code, alone?: true}] = assert_heard(Discord, link, app())
    assert said(link) == %{"type" => 5, "data" => %{"flags" => 64}}

    # One that was copied in part is hidden as well.
    half = command("link", "Ab3")
    assert [%{command: "link", alone?: true}] = assert_heard(Discord, half, app())

    ask = command("ask", "my code is " <> code)
    assert [%{command: "ask", alone?: true}] = assert_heard(Discord, ask, app())
    assert %{"type" => 4, "data" => %{"flags" => 64, "content" => content}} = said(ask)
    refute content =~ code
  end

  test "/person and /forget take no words, and only their writer sees that they arrived" do
    for {name, alone?} <- [{"person", false}, {"forget", true}] do
      asked = interaction(%{"type" => 2, "data" => %{"type" => 1, "name" => name}})
      assert [heard] = assert_heard(Discord, asked, app())
      assert %{kind: :command, command: ^name, text: "", alone?: ^alone?} = heard

      assert %{"type" => 4, "data" => %{"flags" => 64, "content" => "It arrived." <> _rest}} =
               said(asked)
    end
  end

  test "a message that is given to the team is heard with its words, and answered under it" do
    assert [
             %{
               kind: :mention,
               text: "The door is broken",
               message_id: "900",
               from: %{external_id: "41"}
             }
           ] = assert_heard(Discord, given("The door is broken"), app())

    assert %{"type" => 4, "data" => %{"flags" => 64}} = said(given("The door is broken"))

    # A picture alone has no words.
    assert_nothing_heard(Discord, given(""), app())
    assert %{"data" => %{"content" => "This message has no words" <> _rest}} = said(given(""))
  end

  test "a press names its message and its person, and says nothing at once" do
    assert [
             %{
               kind: :press,
               press: %{action: "c:9f:yes", message_id: "901"},
               from: %{external_id: "41"}
             }
           ] = assert_heard(Discord, press(), app())

    assert said(press()) == %{"type" => 6}

    menu = press(%{"data" => %{"component_type" => 3, "custom_id" => "x"}})
    assert_nothing_heard(Discord, menu, app())
  end

  test "another application's, an unknown command and an empty question are nothing, and say so" do
    for request <- [
          command("ask", "Hi", %{"application_id" => "1203948576102938476"}),
          command("other", "Hi"),
          command("ask", "  "),
          interaction(%{"type" => 4, "data" => %{"type" => 1, "name" => "ask"}})
        ] do
      assert_nothing_heard(Discord, request, app())
      assert %{"type" => 4, "data" => %{"flags" => 64}} = said(request)
    end
  end

  test "where the bot may not write, its writer is told so and nothing is heard" do
    sees_only = to_string(Bitwise.bsl(1, 10))
    asked = command("ask", "Hi", %{"app_permissions" => sees_only})
    assert_nothing_heard(Discord, asked, app())
    assert %{"data" => %{"flags" => 64, "content" => "I may not write here." <> _}} = said(asked)

    # In a thread another right counts.
    thread = %{"id" => "70", "type" => 11, "parent_id" => "7"}
    writes = to_string(Bitwise.bsl(1, 10) + Bitwise.bsl(1, 11))

    assert_nothing_heard(
      Discord,
      command("ask", "Hi", %{"channel" => thread, "app_permissions" => writes}),
      app()
    )
  end

  test "what is no request of Discord is refused with no word of it" do
    for body <- ["secret words", ~s({"type":"secret"}), "[1]"] do
      assert {:error, sentence} = Discord.heard(request(body), app())
      refute sentence =~ "secret"
    end
  end

  test "a message calls nobody and shows every sign as it was written, its buttons in rows of five" do
    attrs = %{
      text:
        "**1 < 2** <@41> @everyone # no\n# head\n- one_two ~x~ https://a.test/a_b_c [the shop](https://a.test/?a=(1&b=2)",
      buttons:
        [
          %{label: "Approve", action: "c:9f:yes", tone: :yes},
          %{label: "Decline", action: "c:9f:no", tone: :no},
          %{label: "Open it", url: "https://a.test"}
        ] ++ for(n <- 1..3, do: %{label: "More #{n}", action: "m:#{n}"})
    }

    assert [payload] = assert_rendered(Discord, attrs, app())

    assert payload["content"] ==
             "**1 \\< 2** \\<@41\\> @everyone # no\n\\# head\n- one\\_two \\~x\\~ https://a.test/a_b_c [the shop](https://a.test/?a=%281&b=2)"

    assert %{"allowed_mentions" => %{"parse" => []}, "flags" => 4} = payload

    assert [
             %{
               "type" => 1,
               "components" => [
                 %{"style" => 3, "custom_id" => "c:9f:yes", "label" => "Approve"},
                 %{"style" => 4},
                 %{"style" => 5, "url" => "https://a.test"} = opens,
                 %{"style" => 2},
                 _fifth
               ]
             },
             %{"components" => [%{"label" => "More 3"}]}
           ] = payload["components"]

    refute is_map_key(opens, "custom_id")
  end

  test "no part is longer than Discord takes, however long its signs and addresses are" do
    link = "[page](https://a.test/#{String.duplicate("x", 700)}) "

    for text <- [
          String.duplicate("a_b * ", 700),
          String.duplicate(link, 6),
          String.duplicate("**bold words** ", 300),
          String.duplicate("word ", 900)
        ] do
      parts = assert_rendered(Discord, %{text: text}, app())
      assert match?([_one, _two | _more], parts)
      for part <- parts, do: assert(String.length(part["content"]) <= 2_000)
    end

    # An address no button of Discord holds is a link in the text.
    url = "https://a.test/" <> String.duplicate("x", 600)
    long = %{text: "Read it", buttons: [%{label: "Open", url: url}]}
    assert [%{"content" => content} = payload] = assert_rendered(Discord, long, app())
    assert content == "Read it\n[Open](#{url})"
    refute is_map_key(payload, "components")
  end

  test "an answer stands under the message that was given, and in its thread" do
    attrs = %{text: "Hi", thread: "70", reply_to: "900"}
    assert [payload] = assert_rendered(Discord, attrs, app())
    assert %{"message_id" => "900", "fail_if_not_exists" => false} = payload["message_reference"]

    answers(200, %{"id" => "950"})
    assert Discord.send(payload, "7", app()) == {:ok, "950"}

    assert_received {:asked, "POST", "/api/v10/channels/70/messages", asked, ["Bot " <> @token]}
    refute is_map_key(asked, "thread")

    # A bot that may write and not read here answers no message, and still says it.
    test = self()

    Req.Test.stub(MishkaAutomation.StepType.Net, fn conn ->
      send(test, {:tried, conn.body_params})

      case conn.body_params do
        %{"message_reference" => _message} ->
          conn |> Plug.Conn.put_status(400) |> Req.Test.json(refused(160_002))

        _alone ->
          Req.Test.json(conn, %{"id" => "951"})
      end
    end)

    assert Discord.send(payload, "7", app()) == {:ok, "951"}
  end

  test "what one person alone reads goes by the token of what they did, never with the bot's" do
    alone = &%{text: &1, only_for: "41", handle: &2, reply_to: "900"}
    now = DateTime.to_unix(DateTime.utc_now())

    # /link waits for its answer.
    first = "first:#{now}:#{@interaction}"

    assert [one, two] =
             assert_rendered(Discord, alone.(String.duplicate("word ", 700), first), app())

    answers(200, %{"id" => "950"})
    path = "/api/v10/webhooks/#{@application}/#{@interaction}"
    original = path <> "/messages/@original"
    assert Discord.send(one, "7", app()) == {:ok, "950"}
    assert_received {:asked, "PATCH", ^original, _params, []}
    assert Discord.send(two, "7", app()) == {:ok, "950"}
    assert_received {:asked, "POST", ^path, %{"flags" => 64} = asked, []}
    for key <- ~w(handle message_reference), do: refute(is_map_key(asked, key))

    # A press and a refused /ask said something already.
    [payload] = assert_rendered(Discord, alone.("Not yours", "more:#{now}:abc"), app())
    assert {:ok, _id} = Discord.send(payload, "7", app())
    assert_received {:asked, "POST", _path, %{"flags" => 64}, []}

    # Asked before Discord knows the interaction it waits a second, and later it is too late.
    answers(404, refused(10_015))
    assert Discord.send(payload, "7", app()) == {:wait, 1}

    old = %{payload | "handle" => "more:#{now - 60}:abc"}

    assert {:refused, "Discord lets a command be answered" <> _rest} =
             Discord.send(old, "7", app())

    # A token that ended says nothing of the bot.
    answers(401, refused(50_027))
    assert {:refused, _too_late} = Discord.send(payload, "7", app())
  end

  test "the handle of an event says where its answer goes, and is in no inspect" do
    at = DateTime.to_unix(@now)
    assert [heard] = assert_heard(Discord, command("link", "x"), app())
    assert Interaction.handle(heard.handle) == {:first, at, @interaction}
    refute inspect(heard) =~ @interaction

    for request <- [command("ask", "Hi"), given("Hi"), press()] do
      assert [%{handle: handle}] = assert_heard(Discord, request, app())
      assert {:more, ^at, @interaction} = Interaction.handle(handle)
    end

    for none <- [nil, "", "7012", "later:1:x", "first:x:y"],
        do: assert(Interaction.handle(none) == nil)
  end

  test "a send ends as Discord answers it" do
    [payload] = assert_rendered(Discord, %{text: "Hi"}, app())

    for {status, body, headers, ends} <- [
          {200, %{"id" => "1"}, [], {:ok, "1"}},
          {429, %{"retry_after" => 6.2, "global" => false}, [], {:wait, 7}},
          {429, %{}, [{"retry-after", "9"}], {:wait, 9}},
          {503, %{}, [], {:down, "Discord could not be reached."}},
          {403, %{}, [], {:down, "Discord could not be reached."}},
          {401, refused(0), [], {:denied, "Discord does not know this bot token any more."}},
          {403, refused(50_013), [],
           {:refused, "The bot may not write there. Give its role \"Send Messages\" in it."}},
          {403, refused(50_001), [],
           {:refused,
            "The bot does not see this channel, or the channel is gone. Invite it again."}},
          {404, refused(10_003), [],
           {:refused,
            "The bot does not see this channel, or the channel is gone. Invite it again."}},
          {400, refused(50_035), [],
           {:refused, "Discord refused the message, with its number \u206850035\u2069."}}
        ] do
      answers(status, body, headers)
      assert Discord.send(payload, "7", app()) == ends

      assert_received {:asked, "POST", "/api/v10/channels/7/messages",
                       %{"content" => "Hi"} = asked, ["Bot " <> @token]}

      refute inspect(asked) =~ @token
    end
  end

  test "a cut connection may have arrived, and one that was never made did not" do
    [payload] = assert_rendered(Discord, %{text: "Hi"}, app())

    for {reason, ends} <- [closed: :uncertain, timeout: :uncertain, econnrefused: :down] do
      Req.Test.stub(MishkaAutomation.StepType.Net, &Req.Test.transport_error(&1, reason))
      assert {^ends, sentence} = Discord.send(payload, "7", app())
      refute sentence =~ @token
    end

    assert {:denied, _why} = Discord.send(payload, "7", app(secrets: %{}))
  end

  test "a changed message loses the buttons its new words do not have, and still calls nobody" do
    [payload] = assert_rendered(Discord, %{text: "Approved by Lena"}, app())
    answers(200, %{"id" => "901"})
    assert {:ok, "901"} = Discord.edit(payload, "7", "901", app())

    assert_received {:asked, "PATCH", "/api/v10/channels/7/messages/901",
                     %{
                       "components" => [],
                       "content" => "Approved by Lena",
                       "allowed_mentions" => %{"parse" => []}
                     }, _token}

    answers(404, refused(10_008))
    assert {:refused, "This message is gone in Discord."} = Discord.edit(payload, "7", "1", app())
  end

  test "the check says which application it is, and refuses values of two of them" do
    whole = %{"id" => @application, "name" => "Mishka Shop", "verify_key" => @public}

    check = fn ->
      {:ok, settings} =
        Settings.builder(%{application: @application, public_key: @public, token: @token})

      Discord.check(app(settings: settings))
    end

    answers(200, Map.put(whole, "flags", 0))

    assert {:ok, %{external_id: @application, name: "Mishka Shop", found: [it_is, none]}} =
             check.()

    assert it_is =~ "Mishka Shop"
    assert none == "The bot asks for no privileged intent"
    assert_received {:asked, "GET", "/api/v10/applications/@me", _none, ["Bot " <> @token]}

    answers(200, Map.put(whole, "flags", Bitwise.bsl(1, 19)))
    assert {:ok, %{found: [_it_is, "It has a privileged intent" <> _rest]}} = check.()

    answers(200, %{whole | "id" => "1203948576102938476"})
    assert {:error, "This token belongs to another application" <> _rest} = check.()

    answers(200, %{whole | "verify_key" => String.duplicate("0", 64)})
    assert {:error, "This is not the public key of the application" <> _rest} = check.()

    answers(401, refused(0))
    assert {:error, "Discord does not know this bot token." <> _rest} = check.()

    answers(500, %{})
    assert {:error, "Discord did not answer." <> _rest} = check.()
  end

  test "it tells Discord its commands, and takes them back" do
    commands = "/api/v10/applications/#{@application}/commands"
    answers(200, %{})
    assert {:ok, [_sentence]} = Discord.setup(app())
    assert_received {:asked, "PUT", ^commands, %{"_json" => told}, ["Bot " <> @token]}

    assert [
             %{"name" => "ask", "type" => 1, "options" => [%{"required" => true}]},
             %{"name" => "link", "type" => 1},
             %{"name" => "cards", "type" => 1, "options" => [%{"required" => false}]},
             %{"name" => "person", "type" => 1} = person,
             %{"name" => "forget", "type" => 1} = forget,
             %{"name" => "Give to the team", "type" => 3} = give
           ] = told

    refute is_map_key(give, "description")
    for bare <- [person, forget], do: refute(is_map_key(bare, "options"))
    for command <- told, do: assert(command["contexts"] == [0, 1])

    answers(400, refused(50_035))
    assert {:error, "Discord refused the commands" <> _rest} = Discord.setup(app())

    answers(200, %{})
    assert Discord.teardown(app()) == :ok
    assert_received {:asked, "PUT", ^commands, %{"_json" => []}, _token}
    assert Discord.teardown(app(settings: nil, secrets: %{})) == :ok
  end

  test "the channel of a thread is named by Discord" do
    answers(200, %{"id" => "7", "name" => "general"})
    assert Discord.named({:room, "7"}, app()) == {:ok, "#general"}
    assert_received {:asked, "GET", "/api/v10/channels/7", _none, _token}

    answers(404, refused(10_003))
    assert Discord.named({:room, "7"}, app()) == :unknown
    assert Discord.named({:person, "41"}, app()) == :unknown
  end

  # Two servers, or one, and the roles of each.
  defp servers(names) do
    roles = [
      %{"id" => "71", "name" => "editors"},
      %{"id" => "72", "name" => "Admins"},
      %{"id" => "79", "name" => "Mishka Shop", "tags" => %{"bot_id" => @application}}
    ]

    Req.Test.stub(MishkaAutomation.StepType.Net, fn
      %{request_path: "/api/v10/users/@me/guilds"} = conn ->
        Req.Test.json(conn, for({id, name} <- names, do: %{"id" => id, "name" => name}))

      %{request_path: "/api/v10/guilds/" <> rest} = conn ->
        [id, "roles"] = String.split(rest, "/")
        Req.Test.json(conn, [%{"id" => id, "name" => "@everyone"} | roles])
    end)
  end

  test "whoever writes in a server has their roles with them, and nobody in a private chat" do
    user = %{"id" => "41", "username" => "lena"}

    heard = fn member ->
      {:ok, [heard]} = Discord.heard(command("ask", "Hello", member), app())
      heard.from.roles
    end

    assert heard.(%{"member" => %{"user" => user, "roles" => ["71", "72"]}}) == ["71", "72"]
    assert heard.(%{"member" => %{"user" => user, "roles" => "71"}}) == []
    assert heard.(%{"member" => %{"user" => user}}) == []

    direct = %{
      "member" => nil,
      "user" => user,
      "guild_id" => nil,
      "channel" => %{"id" => "8", "type" => 1}
    }

    assert heard.(direct) == []
  end

  test "the roles of its servers are told by name, with the server where there are more" do
    servers(%{"1" => "Shop"})

    assert Discord.roles(app()) ==
             {:ok, [%{id: "72", name: "Admins"}, %{id: "71", name: "editors"}]}

    servers(%{"1" => "Shop", "2" => "Club"})
    assert {:ok, roles} = Discord.roles(app())

    assert Enum.sort(Enum.map(roles, & &1.name)) ==
             ["Admins (Club)", "Admins (Shop)", "editors (Club)", "editors (Shop)"]

    servers(%{})
    assert Discord.roles(app()) == {:ok, []}

    for {status, body, why} <- [
          {401, refused(0), "does not know this bot token"},
          {403, refused(50_001), "50001"},
          {500, %{}, "Try again in a minute"},
          {429, %{}, "Try again in a minute"}
        ] do
      answers(status, body)
      assert {:error, sentence} = Discord.roles(app())
      assert sentence =~ why
    end
  end

  test "the invite link asks to see channels and to write, and for nothing else" do
    {:ok, guide} = Discord.guide(app())
    refute inspect(guide) =~ @token
    [_make, _values, address, invite, _try] = guide.steps
    assert address.code == "https://shop.test/hook"

    assert %{query: query, host: "discord.com"} = URI.parse(invite.code)

    assert %{
             "client_id" => @application,
             "scope" => "bot applications.commands",
             "permissions" => may
           } = URI.decode_query(query)

    assert String.to_integer(may) ==
             Enum.sum(for right <- [10, 11, 38], do: Bitwise.bsl(1, right))
  end

  test "each value is asked for in words when it is another one" do
    right = %{application: @application, public_key: @public, token: @token}
    assert {:ok, _settings} = Settings.builder(right)

    assert {:ok, %{public_key: @public}} =
             Settings.builder(%{right | public_key: String.upcase(@public) <> " "})

    for {field, wrong} <- [
          application: "",
          application: "Mishka",
          public_key: "",
          public_key: "3f9a",
          token: "",
          token: String.duplicate("a", 32)
        ] do
      assert {:error, errors} = Settings.builder(Map.put(right, field, wrong))
      assert [%{field: ^field, message: message}] = List.wrap(errors)
      assert message =~ "."
      if wrong != "", do: refute(message =~ wrong)
    end
  end
end
