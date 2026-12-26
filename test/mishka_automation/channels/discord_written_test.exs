# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.DiscordWrittenTest do
  @moduledoc """
  A message of Discord's Gateway read into what every platform tells (#51). The messages are written
  from Discord's documentation, not recorded.
  """

  use ExUnit.Case, async: true

  import MishkaAutomation.Test.PlatformCase

  alias MishkaAutomation.Channels.Discord
  alias MishkaAutomation.Channels.Discord.Written

  @me "1203948576102938475"
  @id "1454045107814400001"

  defp app, do: account("discord", secrets: %{token: "no real one"})

  defp told(more), do: request(Written.body(Map.merge(message(), more), @me))

  defp message do
    %{
      "id" => @id,
      "channel_id" => "7",
      "channel_type" => 0,
      "guild_id" => "77",
      "content" => "<@#{@me}> When do you open?",
      "mentions" => [%{"id" => @me, "username" => "helper"}],
      "author" => %{"id" => "41", "username" => "lena", "global_name" => "Lena Fischer"},
      "member" => %{"nick" => "Lena F.", "roles" => ["501", "502"]}
    }
  end

  defp direct(text),
    do: told(%{"guild_id" => nil, "member" => nil, "channel_type" => 1, "content" => text})

  test "a mention is what was said without the bot's name, with who and where" do
    assert [heard] = assert_heard(Discord, told(%{}), app())

    assert %{kind: :mention, text: "When do you open?", event_id: @id, message_id: @id} = heard
    assert %{external_id: "7", kind: :group, thread: nil} = heard.room
    assert %{external_id: "41", name: "Lena F.", roles: ["501", "502"], bot?: false} = heard.from
    assert heard.at == ~U[2025-12-26 09:36:08.554Z]
    assert heard.handle == nil
  end

  test "a direct message has no server, no role, and the name its writer shows" do
    assert [heard] = assert_heard(Discord, direct("Hi"), app())
    assert %{kind: :direct, text: "Hi", room: %{external_id: "7", kind: :direct}} = heard
    assert %{name: "Lena Fischer", roles: []} = heard.from
  end

  test "an answer to a message of the bot says which one, and one to somebody else is a mention" do
    of = fn author ->
      %{
        "content" => "And on Sunday?",
        "message_reference" => %{"message_id" => "900"},
        "referenced_message" => %{"id" => "900", "author" => %{"id" => author}}
      }
    end

    assert [%{kind: :reply, reply_to: "900"}] = assert_heard(Discord, told(of.(@me)), app())
    assert [%{kind: :mention, reply_to: "900"}] = assert_heard(Discord, told(of.("42")), app())
  end

  test "people, roles, channels and signs of a server are words" do
    text = "<@!#{@me}> ask <@42> and <@99>, <@&501> in <#7> <a:wave:1> <:ok:2> <b>"
    omar = %{"id" => "42", "username" => "omar", "global_name" => "Omar Haddad"}
    more = %{"content" => text, "mentions" => [omar, %{"id" => @me}]}
    assert [heard] = assert_heard(Discord, told(more), app())
    assert heard.text == "ask @Omar Haddad and @somebody, @role in #channel :wave: :ok: <b>"
  end

  test "a command that was written after the bot's name is that command" do
    for {text, command, words} <- [
          {"/person", "person", ""},
          {"/cards", "cards", ""},
          {"/cards off", "cards", "off"},
          {"/ask When?", "ask", "When?"},
          {"/link ABCD", "link", "ABCD"}
        ] do
      assert [heard] = assert_heard(Discord, told(%{"content" => "<@#{@me}> " <> text}), app())
      assert %{kind: :command, command: ^command, text: ^words, alone?: false} = heard
    end

    for text <- ["/ask", "/etc/hosts is wrong"],
        do: assert([%{kind: :direct, text: ^text}] = assert_heard(Discord, direct(text), app()))
  end

  test "what is not for the bot, or has no words, is nothing" do
    for more <- [
          %{"content" => "<@#{@me}>"},
          %{"content" => ""},
          %{"mentions" => []},
          %{"mentions" => [%{"id" => "42"}]},
          %{"mentions" => [], "mention_everyone" => true},
          %{"author" => %{"id" => "9", "bot" => true}},
          %{"webhook_id" => "9"},
          %{"guild_id" => nil, "channel_type" => 3, "mentions" => []}
        ],
        do: assert_nothing_heard(Discord, told(more), app())
  end

  test "a message of a thread is of its channel, which Discord is asked for" do
    test = self()

    Req.Test.stub(MishkaAutomation.StepType.Net, fn conn ->
      send(test, {:asked, conn.method, conn.request_path})
      Req.Test.json(conn, %{"id" => "70", "type" => 11, "parent_id" => "7", "name" => "Shipping"})
    end)

    for type <- [11, nil] do
      more = %{"channel_id" => "70", "channel_type" => type}
      assert [%{room: room}] = assert_heard(Discord, told(more), app())
      assert %{external_id: "7", thread: "70", kind: :group} = room
      assert_received {:asked, "GET", "/api/v10/channels/70"}
    end

    # Unplaced it would slip past the rules of its channel.
    Req.Test.stub(MishkaAutomation.StepType.Net, &Plug.Conn.send_resp(&1, 503, ""))
    more = %{"channel_id" => "70", "channel_type" => 11}

    assert {:error, "Discord told a message that could not" <> _rest} =
             Discord.heard(told(more), app())
  end

  test "what is no message is an error, and a signed request is never read as one" do
    for body <- ["", "[]", "{}", ~s({"me":"1","message":{}})],
        do: assert({:error, _sentence} = Discord.heard(request(body), app()))

    signed = %{told(%{}) | headers: %{"x-signature-ed25519" => "00"}}
    assert {:error, "Discord sent something that is not" <> _rest} = Discord.heard(signed, app())
  end
end
