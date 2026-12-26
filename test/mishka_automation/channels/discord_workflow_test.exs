# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.DiscordWorkflowTest do
  @moduledoc """
  A site with its application on Discord (#50), played by the practice chat: `/ask` starts a workflow
  and is answered in its channel, a given message is answered under it, a card is answered by its button,
  and a person links with a code nobody else sees.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.{Discord, PostStep, Practice, Rooms}
  alias MishkaAutomation.Channels.Discord.SendStep
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.StepType

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    %{chat: connect_chat!(ctx, plays: "discord", name: "Desk")}
  end

  defp ask(chat, text, opts \\ []),
    do: say(chat, "/ask " <> text, Keyword.put_new(opts, :in, group()))

  # What people did: Discord's own test with a wrong signature is a refused line.
  defp told(chat), do: chat |> events() |> Enum.reject(&(&1.state == :refused))

  defp room_of(chat, kind), do: chat |> rooms() |> Enum.find(&(&1.kind == kind))

  defp lines_of(chat, room) do
    {:ok, bot} = World.bot(chat.token)
    bot.rooms[room.id].lines
  end

  defp answering!(ctx, settings) do
    draft = %{
      "meta" => %{"name" => "Answer"},
      "triggers" => [
        %{
          "type" => "chat",
          "settings" => Map.put(settings, "channel", Rooms.account_key(ctx.chat.account.id))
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
  end

  defp let_out(ctx) do
    for wait <-
          Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false, page: false),
        do:
          {:ok, _yes} =
            MishkaAutomation.answer_wait(wait, %{"answer" => "approved"}, opts(ctx))

    drain()
  end

  test "it is connected once Discord tested its address, and Discord knows its commands", ctx do
    assert %{account: %{state: :connected, name: "Desk", external_id: id} = account} =
             read(ctx.chat)

    assert id == Practice.Discord.keys(ctx.chat.token)["application"]
    assert account.shaken_at
    assert %{"application" => ^id, "public_key" => _key} = account.settings
    refute inspect(account) =~ ctx.chat.token

    {:ok, bot} = World.bot(ctx.chat.token)

    assert Enum.map(bot.commands, & &1["name"]) == [
             "ask",
             "link",
             "cards",
             "person",
             "forget",
             "Give to the team"
           ]

    assert inspect(account.found) =~
             ~s(/ask, /link, /cards, /person, /forget and \\"Give to the team\\")

    assert ask(ctx.chat, "Hi") == 200
    assert World.again(ctx.chat.token) == 200
    assert World.again(ctx.chat.token, sign: :wrong) == 401
    assert World.again(ctx.chat.token, sign: :none) == 401
    drain()

    assert [%{repeats: 1, kind: :command, command: "ask"}] = told(ctx.chat)

    assert ["wrong", "wrong", "unsigned"] =
             for(%{state: :refused, note: why} <- events(ctx.chat), do: why)
  end

  test "an address that lets a wrong signature through, or none, is not saved", ctx do
    token = Practice.Discord.make_app("Another", ctx.site.id)
    address = Channels.Accounts.address(ctx.chat.account, "localhost")

    # It is another application's: its real test is refused.
    assert {:error, "This address did not pass the test" <> _rest} =
             Practice.Discord.save_address(token, address)

    assert {:error, _sentence} = Practice.Discord.save_address(token, "not an address")
    assert World.deliver(token, %{}) == :nowhere
  end

  test "Discord sends nothing a channel or a direct chat says", ctx do
    assert say(ctx.chat, "Lunch?", in: group()) == :kept
    assert say(ctx.chat, "@Desk when?", in: group()) == :kept
    assert say(ctx.chat, "Hi") == :kept
    assert say(ctx.chat, "/other x") == :kept
    assert told(ctx.chat) == []
  end

  test "/ask is shown at once, starts a workflow, and is answered in its channel", ctx do
    step(ctx.chat, :rule, ctx.admin, %{work: "everyone"})
    answering!(ctx, %{"starts_with" => "/ask"})

    ask(ctx.chat, "when do *you* open?")
    assert [_typed, shown] = lines_of(ctx.chat, group())
    assert %{text: "> when do *you* open?", only_for: nil} = shown

    drain()
    let_out(ctx)

    assert %{text: "On it, Lena Fischer: when do *you* open?", only_for: nil} =
             ctx.chat |> lines_of(group()) |> List.last()

    assert %{name: "#support-chat", kind: :group} = room_of(ctx.chat, :group)
  end

  test "a given message is answered under it, and only its giver is told that it was given",
       ctx do
    step(ctx.chat, :rule, ctx.admin, %{work: "everyone"})
    answering!(ctx, %{})
    say(ctx.chat, "The door is broken", in: group())
    [written] = lines_of(ctx.chat, group())

    assert give(ctx.chat, in: group(), as: %{id: "42", name: "Omar Haddad"}) == 200
    assert %{only_for: "42"} = ctx.chat |> lines_of(group()) |> List.last()

    drain()
    let_out(ctx)

    assert [%{kind: :mention, text: "The door is broken", from_external_id: "42"}] =
             told(ctx.chat)

    assert %{text: "On it, Omar Haddad" <> _rest, reply_to: under} =
             ctx.chat |> lines_of(group()) |> List.last()

    assert under == written.id
  end

  test "who may not start it is told so alone, by the token of what they typed", ctx do
    answering!(ctx, %{"starts_with" => "/ask"})
    ask(ctx.chat, "when?")
    drain()

    assert %{text: "Only people who linked their account" <> _rest, only_for: "41"} =
             ctx.chat |> lines_of(group()) |> List.last()

    assert [%{sealed_handle: nil}] = told(ctx.chat)
    for sent <- deliveries(ctx.chat), do: assert(sent.sealed_handle == nil)
  end

  test "a person links on the server itself, since nobody else sees the code", ctx do
    {:ok, row} = make_code(ctx.chat, ctx.admin, ctx.admin)
    assert say(ctx.chat, "/link " <> row.__metadata__.code, in: group()) == 200
    drain()

    assert [%{text: nil, note: "A person linked their account.", alone?: true}] = told(ctx.chat)
    assert %{only_for: "41"} = ctx.chat |> lines_of(group()) |> List.last()

    # After /ask it is seen by nobody else either.
    {:ok, row} = make_code(ctx.chat, ctx.admin, ctx.admin)
    lena = %{id: "42", name: "Omar Haddad"}
    ask(ctx.chat, row.__metadata__.code, as: lena)
    drain()
    assert %{note: "A person linked their account."} = List.last(events(ctx.chat))
    assert %{only_for: "42"} = ctx.chat |> lines_of(group()) |> List.last()
  end

  test "a person links in the direct chat with the bot too", ctx do
    :ok = link!(ctx.chat, ctx.admin)
    assert [%{text: nil}] = told(ctx.chat)
  end

  test "its own step writes with a button, only in a room of Discord", ctx do
    ask(ctx.chat, "Hi")
    drain()
    context = %{site_id: ctx.site.id, actor: ctx.admin, key: "one", data: %{}}

    {:ok, settings} =
      PostStep.Settings.builder(%{
        room: Rooms.key(room_of(ctx.chat, :group)),
        text: "**{{input.title}}** is live",
        button: "Read it",
        button_url: "https://shop.test/mug"
      })

    params = %{settings: settings, input: %{"input" => %{"title" => "The mug"}}}
    assert {:ok, %{outcome: "sent"}} = SendStep.run(params, context)
    drain()

    assert %{text: "**The mug** is live", buttons: [%{"url" => "https://shop.test/mug"}]} =
             ctx.chat |> lines_of(group()) |> List.last()

    other = connect_chat!(ctx)
    [theirs] = rooms(other)
    {:ok, wrong} = PostStep.Settings.builder(%{room: Rooms.key(theirs), text: "Hi"})
    assert [missing] = SendStep.sandbox_warnings(wrong, context)
    assert missing =~ "Discord"
  end

  test "switched off for the site, its step is missing and nothing is heard or sent", ctx do
    ask(ctx.chat, "Hi")
    drain()
    assert %{used: 0, title: "Discord"} = Installed.fetch(Discord.plugin(), ctx.site.id)
    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Discord.plugin(), false)
    assert "discord.send_message" in StepType.off_keys(ctx.site.id)
    refute "slack.send_message" in StepType.off_keys(ctx.site.id)
    assert ask(ctx.chat, "Again") == 429
  end

  test "disconnected, Discord forgets its commands and every request is refused", ctx do
    ask(ctx.chat, "Hi")
    drain()
    %{account: %{state: :disconnected}} = step(ctx.chat, :disconnect, ctx.admin, %{why: "Moved"})
    {:ok, bot} = World.bot(ctx.chat.token)
    assert bot.commands == []
    assert World.again(ctx.chat.token) in [401, :kept]

    :ok = World.given(ctx.chat.token, %{commands: [%{"name" => "ask"}]})
    assert ask(ctx.chat, "Hi") == 401
  end

  test "another site has nothing of it, and its own application is another door", ctx do
    ask(ctx.chat, "Hi")
    drain()
    other = create_site!()
    assert Rooms.options(other.id, :system) == []
    assert Rooms.fetch(other.id, Rooms.key(room_of(ctx.chat, :group))) == nil

    assert {:error, _none} =
             Channels.deliver(other.id, room_of(ctx.chat, :group).id, %{text: "x"}, "k")

    second = connect_chat!(ctx, plays: "discord", name: "Second")
    assert ask(second, "Only mine") == 200
    drain()
    assert ["Hi"] = Enum.map(told(ctx.chat), & &1.text)
    assert ["Only mine"] = Enum.map(told(second), & &1.text)
  end
end
