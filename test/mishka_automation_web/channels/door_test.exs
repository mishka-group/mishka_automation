# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.DoorTest do
  @moduledoc """
  The address of a chat account (#48), called as its platform calls it: what is proven is kept once
  and told once, and nothing else is.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{ChannelAccount, ChannelEvent, Events, Scope}
  alias MishkaAutomation.Channels.{Accounts, Door, Inbox}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Test.ChatPlatform
  alias MishkaAutomation.Test.Hooks.HearsChats

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(Events.channel_heard(), HearsChats)
    Process.register(self(), :door_test)
    %{chat: connect_chat!(ctx)}
  end

  # What was said after the account was connected.
  defp said(chat), do: chat |> events() |> Enum.reject(&(&1.state == :kept))

  test "a request is kept, answered, and told once by its job", %{chat: chat} do
    watch_telemetry([Door.arrived_event(), Inbox.told_event()])
    {event, 200} = World.say(chat.token, room(), person(), "When do you open?")

    assert [%{state: :waiting, text: "When do you open?", from_name: "Lena Fischer"}] = said(chat)
    refute_received {:heard, _nothing_before_the_job}

    drain()
    assert_received {:heard, %{kind: :direct, text: "When do you open?"} = heard}
    assert {heard.account_id, heard.event_id} == {chat.account.id, event["id"]}
    assert [%{id: room_id, name: "Lena Fischer", kind: :direct}] = rooms(chat)
    assert heard.room.id == room_id
    assert [%{state: :told, taken_by: "probe", note: "It was read."}] = said(chat)

    assert World.deliver(chat.token, event) == 200
    drain()
    refute_received {:heard, _again}
    assert [%{repeats: 1, state: :told}] = said(chat)
    assert_received {_event, _ref, %{events: 1}, %{result: :kept}}
    assert_received {_event, _ref, %{events: 0}, %{result: :repeated}}
  end

  test "a press carries its handle, which is sealed in the row and gone once it was told", ctx do
    {%{"handle" => handle}, 200} =
      World.press(ctx.chat.token, room(), person(), "m1", "c:9f3a:yes")

    assert [%{press_action: "c:9f3a:yes", sealed_handle: sealed} = row] = said(ctx.chat)
    assert is_binary(sealed) and sealed != handle
    refute inspect(row) =~ sealed

    drain()
    assert_received {:heard, %{kind: :press, handle: ^handle, press: %{message_id: "m1"}}}
    assert [%{sealed_handle: nil}] = said(ctx.chat)
  end

  test "a platform's test of the address is answered as plain text, and only when it is proven",
       ctx do
    :ok = plug_in(:platforms, ChatPlatform.Hook)

    {:ok, account} =
      Scope.create(ChannelAccount, :connect, %{platform: "probe.chat"}, ctx.admin, ctx.site.id)

    %{account: account} =
      step(%{account: account}, :check, ctx.admin, %{values: %{"signing" => "s1"}})

    body = ~s({"test":"<script>1</script>"})
    path = "/webhooks/automation_probe.chat/#{account.token}"

    ask = fn secret ->
      body
      |> ChatPlatform.signed(secret, DateTime.utc_now())
      |> Enum.reduce(build_conn_for_host(), fn {name, value}, conn ->
        put_req_header(conn, name, value)
      end)
      |> put_req_header("content-type", "application/json")
      |> post(path, body)
    end

    assert %{"error" => "refused"} = "s2" |> ask.() |> json_response(401)

    answered = ask.("s1")
    assert response(answered, 200) == body
    assert ["text/plain" <> _charset] = get_resp_header(answered, "content-type")
    assert get_resp_header(answered, "x-content-type-options") == ["nosniff"]
  end

  test "what is not the platform's own is refused, with a line that says nothing of it", ctx do
    {event, 200} = World.say(ctx.chat.token, room(), person(), "Hi")
    secret = Map.merge(event, %{"id" => "another", "text" => "secret words"})

    for sign <- [:wrong, :none],
        do: assert(World.deliver(ctx.chat.token, secret, sign: sign) == 401)

    refused = Enum.filter(events(ctx.chat), &(&1.state == :refused))
    assert Enum.map(refused, & &1.note) == ["wrong", "unsigned"]
    refute inspect(refused, limit: :infinity) =~ "secret words"
  end

  test "an address of no account, of another platform or of another site is not here", ctx do
    path = URI.parse(Accounts.address(ctx.chat.account, "localhost")).path
    other = create_site!()
    cache_site(other)

    for {host, path} <- [
          {"localhost", path <> "x"},
          {"localhost", String.replace(path, "automation_practice", "automation_telegram")},
          {other.host, path}
        ] do
      assert build_conn_for_host(host)
             |> put_req_header("content-type", "application/json")
             |> post(path, "{}")
             |> json_response(404)
    end
  end

  test "a message for nobody is nothing for the site, unless the account reads every one", ctx do
    assert say(ctx.chat, "Lunch?", in: group()) == 200
    assert said(ctx.chat) == []

    step(ctx.chat, :listen, ctx.admin, %{way: "every"})
    assert say(ctx.chat, "Lunch?", in: group()) == 200
    assert [%{kind: :room}] = said(ctx.chat)
  end

  test "a paused account keeps what arrives, and tells it once it goes on", ctx do
    paused = step(ctx.chat, :pause, ctx.admin)
    assert say(paused, "Are you there?") == 200
    drain()
    assert [%{state: :waiting}] = said(paused)

    step(paused, :resume, ctx.admin)
    drain()
    assert_received {:heard, %{text: "Are you there?"}}
    assert [%{state: :told}] = said(paused)
  end

  test "an ended account has no secret, refuses everything, and tells what waited to nobody",
       ctx do
    assert say(ctx.chat, "Hi") == 200
    ended = step(ctx.chat, :disconnect, ctx.admin, %{why: "We moved"})

    assert %{state: :disconnected, sealed_secrets: nil} = read(ended).account
    assert {:ok, %{address: nil, secret: nil}} = World.bot(ctx.chat.token)

    World.point(ctx.chat.token, Accounts.address(ended.account, "localhost"), "old")
    assert say(ended, "Hi again") == 401
    drain()
    refute_received {:heard, _nothing}
  end

  test "what was heard is deleted at night once it is older than the days of its account", ctx do
    assert say(ctx.chat, "Old") == 200
    assert say(ctx.chat, "New") == 200
    drain()
    [old, _new] = said(ctx.chat)

    aged = DateTime.add(DateTime.utc_now(), -91, :day)

    old
    |> Ecto.Changeset.change(inserted_at: aged)
    |> Application.fetch_env!(:mishka_cms_core, :repo).update!()

    input = Ash.ActionInput.for_action(ChannelEvent, :trim, %{}, tenant: ctx.site.id)
    assert Ash.run_action!(input, authorize?: false) == 1
    assert [%{text: "New"}] = said(ctx.chat)
  end

  test "the rooms of an account that ended are kept for 30 days, for its next connecting", ctx do
    ended = step(ctx.chat, :disconnect, ctx.admin, %{why: "We moved"})
    input = Ash.ActionInput.for_action(ChannelEvent, :trim, %{}, tenant: ctx.site.id)
    Ash.run_action!(input, authorize?: false)
    assert [_room] = rooms(ended)

    read(ended).account
    |> Ecto.Changeset.change(ended_at: DateTime.add(DateTime.utc_now(), -31, :day))
    |> Application.fetch_env!(:mishka_cms_core, :repo).update!()

    Ash.run_action!(input, authorize?: false)
    assert rooms(ended) == []
  end

  test "more than 600 requests in a minute are turned away with a time", ctx do
    MishkaCmsCore.Runtime.States.RateLimitState.set(
      "channel_door:" <> ctx.chat.account.id,
      60_000,
      600
    )

    assert say(ctx.chat, "Hi") == 429
    assert said(ctx.chat) == []
  end
end
