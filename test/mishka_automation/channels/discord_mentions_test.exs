# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.DiscordMentionsTest do
  @moduledoc """
  What Discord tells over the connection a site keeps (#51), on its way to a workflow: a mention, an
  answer to the bot and a direct message are one row each, once, on the account of the connection alone.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Channels.Discord.Gateway
  alias MishkaAutomation.Channels.Door
  alias MishkaAutomation.Channels.Platform.Request
  alias MishkaAutomation.Channels.Practice.Discord.Gateway, as: Discord
  alias MishkaAutomation.Channels.Practice.World

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    ref = :telemetry_test.attach_event_handlers(self(), [Gateway.event(), Door.arrived_event()])
    on_exit(fn -> :telemetry.detach(ref) end)
    chat = connect_chat!(ctx, plays: "discord", name: "Desk")
    %{chat: chat, ref: ref, tasks: start_supervised!(Task.Supervisor)}
  end

  defp listen(%{chat: %{account: account, token: token}} = ctx) do
    pid =
      start_supervised!(
        {Gateway,
         site_id: account.site_id,
         account_id: account.id,
         secrets: fn -> %{token: token} end,
         tasks: ctx.tasks,
         wire: Discord,
         hear: &hear(account, &1)}
      )

    event = Gateway.event()
    id = account.id
    assert_receive {^event, _ref, _wait, %{account_id: ^id, state: :ready}}
    pid
  end

  defp hear(account, body) do
    {:ok, request} = Request.builder(%{body: body, at: DateTime.utc_now()})
    Door.take(account.site_id, account.id, request)
  end

  # How the next message that was told ended.
  defp arrived(ctx) do
    event = Door.arrived_event()
    id = ctx.chat.account.id
    assert_receive {^event, _ref, %{events: events}, %{account_id: ^id, result: result}}
    {result, events}
  end

  defp earlier(ctx) do
    event = Door.arrived_event()

    receive do
      {^event, _ref, _events, _about} -> earlier(ctx)
    after
      0 -> :ok
    end
  end

  defp written(chat), do: chat |> events() |> Enum.reject(&(&1.state == :refused))

  setup ctx do
    earlier(ctx)
    :ok
  end

  test "a mention, a direct message and an answer to the bot are a row each", ctx do
    listen(ctx)
    assert say(ctx.chat, "@Desk when do you open?", in: group()) == :told
    assert arrived(ctx) == {:kept, 1}
    assert say(ctx.chat, "And on Sunday?") == :told
    assert arrived(ctx) == {:kept, 1}

    assert [mention, direct] = ctx.chat |> written() |> Enum.sort_by(& &1.at, DateTime)

    assert %{
             kind: :mention,
             text: "when do you open?",
             room_kind: :group,
             from_name: "Lena Fischer"
           } =
             mention

    assert %{kind: :direct, text: "And on Sunday?", room_kind: :direct} = direct
    assert direct.message_id == direct.event_id
    refute mention.room_external_id == direct.room_external_id
    assert DateTime.diff(DateTime.utc_now(), direct.at) in 0..60
  end

  test "a message told twice, as after a line that broke, starts nothing again", ctx do
    listen(ctx)
    say(ctx.chat, "Hi")
    assert arrived(ctx) == {:kept, 1}
    assert World.again(ctx.chat.token) == :told
    assert arrived(ctx) == {:repeated, 0}
    assert [%{repeats: 1}] = written(ctx.chat)
  end

  test "what a channel says to others is not kept", ctx do
    listen(ctx)
    say(ctx.chat, "Lunch anybody?", in: group())
    say(ctx.chat, "Hi")
    assert arrived(ctx) == {:kept, 1}
    assert [%{text: "Hi"}] = written(ctx.chat)
  end

  test "commands go on over HTTP beside it", ctx do
    listen(ctx)
    assert say(ctx.chat, "/ask When?", in: group()) == 200
    assert arrived(ctx) == {:kept, 1}
    assert [%{kind: :command}] = written(ctx.chat)
  end

  test "a connection keeps on its own account and site alone, whatever a message says", ctx do
    account = ctx.chat.account

    body =
      JSON.encode!(%{
        "me" => "9",
        "site_id" => Ash.UUIDv7.generate(),
        "message" => %{
          "id" => "1454045107814400001",
          "channel_id" => "20",
          "content" => "Hi",
          "author" => %{"id" => "41", "username" => "lena"},
          "account_id" => Ash.UUIDv7.generate()
        }
      })

    assert hear(%{account | site_id: Ash.UUIDv7.generate()}, body) == :unknown
    assert hear(%{account | id: Ash.UUIDv7.generate()}, body) == :unknown
    assert written(ctx.chat) == []
    assert hear(account, body) == :ok
    assert [%{site_id: site_id, account_id: account_id}] = written(ctx.chat)
    assert {site_id, account_id} == {account.site_id, account.id}
  end

  test "an account that was taken off hears nothing more, and a paused one keeps it", ctx do
    %{account: paused} = step(ctx.chat, :pause, ctx.admin)
    body = JSON.encode!(%{"me" => "9", "message" => direct("1454045107814400001")})
    assert hear(paused, body) == :ok
    assert arrived(ctx) == {:kept, 1}

    %{account: off} =
      step(%{ctx.chat | account: paused}, :disconnect, ctx.admin, %{why: "Not needed"})

    body = JSON.encode!(%{"me" => "9", "message" => direct("1454045107814400002")})
    assert hear(off, body) == :unknown
  end

  defp direct(id),
    do: %{
      "id" => id,
      "channel_id" => "20",
      "content" => "Hi",
      "author" => %{"id" => "41", "username" => "lena"}
    }
end
