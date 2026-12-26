# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.SlackWorkflowTest do
  @moduledoc """
  A site with its app in Slack (#49), played by the practice chat: a mention starts a workflow and is
  answered in its thread, a card is answered by its button, a person links with a code, and names are
  asked for once.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.{Call, PostStep, Rooms, Slack}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Channels.Slack.SendStep
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.StepType

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    %{chat: connect_chat!(ctx, plays: "slack", name: "Desk")}
  end

  defp mention(chat, text, opts \\ []),
    do: say(chat, "@desk " <> text, Keyword.put_new(opts, :in, group()))

  defp room_of(chat, kind), do: chat |> rooms() |> Enum.find(&(&1.kind == kind))

  defp lines_of(chat, room) do
    {:ok, bot} = World.bot(chat.token)
    bot.rooms[room.id].lines
  end

  test "it is connected once Slack tested its address, with its app and its workspace", ctx do
    assert %{account: %{state: :connected, name: "desk (Practice workspace)", external_id: id}} =
             read(ctx.chat)

    assert "UB" <> _number = id
    assert ctx.chat.account.shaken_at

    assert mention(ctx.chat, "Hi") == 200
    assert World.again(ctx.chat.token) == 200
    assert World.again(ctx.chat.token, sign: :wrong) == 401
    drain()
    assert [%{repeats: 1, kind: :mention}, %{state: :refused}] = events(ctx.chat)
  end

  test "Slack sends no message of a channel that is not for the app", ctx do
    assert say(ctx.chat, "Lunch?", in: group()) == :kept
    assert events(ctx.chat) == []
  end

  test "a room and a person are asked for their names once, and then known", ctx do
    ref = watch_telemetry([Call.event()])

    for text <- ["One", "Two"] do
      mention(ctx.chat, text)
      drain()
    end

    say(ctx.chat, "Three")
    drain()

    assert_received {_event, ^ref, _ms, %{name: "users.info"}}
    assert_received {_event, ^ref, _ms, %{name: "conversations.info"}}
    refute_received {_event, ^ref, _ms, %{name: _again}}

    assert Enum.map(events(ctx.chat), &{&1.room_name, &1.from_name}) == [
             {"#support-chat", "Lena Fischer"},
             {"#support-chat", "Lena Fischer"},
             {"Lena Fischer", "Lena Fischer"}
           ]

    assert ctx.chat |> rooms() |> Enum.map(& &1.name) |> Enum.sort() ==
             ["#support-chat", "Lena Fischer"]
  end

  test "a mention starts a workflow, and its answer stands in the thread that asked", ctx do
    step(ctx.chat, :rule, ctx.admin, %{work: "everyone"})

    draft = %{
      "meta" => %{"name" => "Answer"},
      "triggers" => [
        %{
          "type" => "chat",
          "settings" => %{
            "channel" => Rooms.account_key(ctx.chat.account.id),
            "starts_with" => "/order"
          }
        }
      ],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => [
        %{
          "id" => "say",
          "group" => "one",
          "type" => "cms.send_message",
          "name" => "Answer",
          "settings" => %{
            "channel" => "room.here",
            "text" => "On it, {{input.from}}: {{input.rest}}"
          }
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(opts(ctx)) |> at_level!(4)

    mention(ctx.chat, "/order 12")
    drain()

    for wait <-
          Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false, page: false),
        do:
          {:ok, _yes} =
            MishkaAutomation.answer_wait(wait, %{"answer" => "approved"}, opts(ctx))

    drain()
    assert [asked, answer] = lines_of(ctx.chat, group())
    assert answer.text == "On it, Lena Fischer: 12"
    assert answer.reply_to == asked.id
  end

  test "a person links with the code alone, and a code that others read is burned", ctx do
    :ok = link!(ctx.chat, ctx.admin)
    assert [%{text: nil, note: "A person linked their account."}] = events(ctx.chat)

    {:ok, row} = make_code(ctx.chat, ctx.admin, ctx.admin)
    mention(ctx.chat, row.__metadata__.code)
    drain()

    assert %{note: "A link code was typed where others read it" <> _rest} =
             List.last(events(ctx.chat))

    # What only its writer should read is shown to them alone.
    assert %{only_for: "41"} = ctx.chat |> lines_of(group()) |> List.last()
  end

  test "its own step writes with a button, only in a room of Slack", ctx do
    mention(ctx.chat, "Hi")
    drain()
    room = room_of(ctx.chat, :group)
    context = %{site_id: ctx.site.id, actor: ctx.admin, key: "one", data: %{}}

    {:ok, settings} =
      PostStep.Settings.builder(%{
        room: Rooms.key(room),
        text: "**{{input.title}}** is live",
        button: "Read it",
        button_url: "https://shop.test/mug"
      })

    params = %{settings: settings, input: %{"input" => %{"title" => "The mug"}}}
    assert {:ok, %{outcome: "sent"}} = SendStep.run(params, context)
    drain()

    assert %{text: "*The mug* is live", buttons: [%{"url" => "https://shop.test/mug"}]} =
             ctx.chat |> lines_of(group()) |> List.last()

    other = connect_chat!(ctx)
    [theirs] = rooms(other)
    {:ok, wrong} = PostStep.Settings.builder(%{room: Rooms.key(theirs), text: "Hi"})
    assert [missing] = SendStep.sandbox_warnings(wrong, context)
    assert missing =~ "Slack"
    assert {:error, %{retryable: false}} = SendStep.run(%{settings: wrong}, context)
  end

  test "switched off for the site, its step is missing and nothing is heard or sent", ctx do
    mention(ctx.chat, "Hi")
    drain()
    assert %{used: 0, title: "Slack"} = Installed.fetch(Slack.plugin(), ctx.site.id)
    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Slack.plugin(), false)
    assert "slack.send_message" in StepType.off_keys(ctx.site.id)
    refute "telegram.send_message" in StepType.off_keys(ctx.site.id)
    assert mention(ctx.chat, "Again") == 429

    {:ok, _id} =
      Channels.deliver(ctx.site.id, room_of(ctx.chat, :group).id, %{text: "Hi"}, "one")

    drain()
    assert %{state: :queued, note: "Its plugin is off here."} = List.last(deliveries(ctx.chat))
  end

  test "a send that is slowed down waits, and a token Slack forgot makes the account fail", ctx do
    say(ctx.chat, "Hi")
    drain()
    room = room_of(ctx.chat, :direct)
    answer_with(ctx.chat, {:wait, 30})
    {:ok, _id} = Channels.deliver(ctx.site.id, room.id, %{text: "One"}, "one")
    drain()
    assert [%{state: :queued}] = deliveries(ctx.chat)

    answer_with(ctx.chat, :denied)

    assert {:denied, _why} =
             Slack.send(%{"method" => "chat.postMessage", "text" => "x"}, "D41", value(ctx))
  end

  defp value(ctx),
    do: ctx.chat |> read() |> Map.fetch!(:account) |> Channels.Accounts.value(Slack, "localhost")

  test "another site has nothing of it", ctx do
    mention(ctx.chat, "Hi")
    drain()
    other = create_site!()
    assert Rooms.options(other.id, :system) == []
    assert Rooms.fetch(other.id, Rooms.key(room_of(ctx.chat, :group))) == nil

    assert {:error, _none} =
             Channels.deliver(other.id, room_of(ctx.chat, :group).id, %{text: "x"}, "k")
  end
end
