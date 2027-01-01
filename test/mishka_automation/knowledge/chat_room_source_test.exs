# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ChatRoomSourceTest do
  @moduledoc """
  A room of a chat as a source of notes (#46, `MishkaAutomation.Knowledge.Source.ChatRoom`), against the practice
  chat: the room is told first, only what is marked, linked or everything said after that is kept, from whom the
  source says, and what somebody wrote goes when they ask to be forgotten.
  """

  # serve_localhost!/1 caches the master site for the whole node, and a stand-in provider answers.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.BotDesk, only: [answers: 2, bot!: 1, desk: 1, now: 1]
  import MishkaAutomation.Test.Chat
  import MishkaAutomation.Test.Knowledge, except: [index!: 1]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Knowledge.Source.ChatRoom

  alias MishkaAutomation.{
    KnowledgeCapture,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeSource,
    Scope
  }

  alias MishkaCmsCore.Accounts.AdminSite

  @omar %{id: "42", name: "Omar Haddad"}

  setup :serve_localhost!
  setup ctx, do: %{admin: create_user_with_permissions!(["*"], site_id: ctx.site.id)}
  setup :automation_site
  setup :desk

  setup ctx do
    memory =
      KnowledgeMemory
      |> Ash.Query.filter(project_id == ^ctx.project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    chat = ctx |> connect_chat!() |> step(:listen, ctx.admin, %{way: "every"})
    link!(chat, ctx.admin)
    say(chat, "Before the room was told", in: group())
    drain()
    room = chat |> rooms() |> Enum.find(&(&1.kind == :group))
    %{chat: chat, group: room, memory: memory}
  end

  defp lives!(ctx) do
    answers(ctx, "Noted.")
    {:ok, room} = Scope.update(now(ctx.group), :arrange, %{bot_id: bot!(ctx).id}, ctx.admin)
    room
  end

  # A source whose room was told.
  defp told!(ctx, opts \\ []) do
    room = lives!(ctx)
    source = add!(ctx, [room_id: room.id] ++ opts)
    assert %{told_at: nil, last_run: %{"sentence" => first}} = run_source!(source)
    assert first =~ "The room is told first"
    drain()
    source |> run_source!() |> reload()
  end

  defp add!(ctx, opts),
    do: source!(ctx.memory, ctx.admin, [kind: "chat_room", address: nil] ++ opts)

  defp reload(source), do: Ash.reload!(source, tenant: source.site_id, authorize?: false)

  defp write(ctx, text, opts \\ []) do
    say(ctx.chat, text, [in: group()] ++ opts)
    drain()
  end

  defp texts(ctx) do
    KnowledgeNote
    |> Ash.Query.filter(memory_id == ^ctx.memory.id)
    |> Ash.Query.load(:current_version)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(& &1.current_version.text)
    |> Enum.sort()
  end

  defp group_says(ctx), do: ctx.chat |> lines(in: group()) |> List.last() |> elem(1)

  defp refusal({:error, %{errors: [%{field: field, message: message} | _more]}}),
    do: {field, message}

  defp try_add(ctx, params, by \\ nil) do
    params = Map.merge(%{kind: "chat_room", memory_id: ctx.memory.id}, params)
    Scope.create(KnowledgeSource, :add, params, by || ctx.admin, ctx.site.id)
  end

  test "keeps what a linked person marks once the room was told, and nothing written before",
       ctx do
    source = told!(ctx)
    assert %{name: "Practice chat · Support chat", told_at: %DateTime{}} = source
    assert group_says(ctx) =~ ~s(write to me with "keep" in front)
    assert texts(ctx) == []

    write(ctx, "@Shop helper keep: the shop is closed on Friday")
    assert group_says(ctx) == "I keep it for the notes."
    write(ctx, "We talk about something else")
    write(ctx, "@Shop helper keep: mine too", as: @omar)
    assert group_says(ctx) =~ "linked their account"

    run_source!(source)
    assert texts(ctx) == ["the shop is closed on Friday"]

    # A run that finds it treats it as words from outside.
    assert [%{from_outside: true}] =
             KnowledgeNote
             |> Ash.Query.filter(memory_id == ^ctx.memory.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    # The next run keeps none of it twice.
    assert %{last_run: %{"kept" => 0, "unchanged" => 1}} = run_source!(source)
  end

  test "keeps the message a keep answers, when it was written after the room was told", ctx do
    source = told!(ctx)
    [before | _more] = for %{text: "Before" <> _rest} = event <- events(ctx.chat), do: event
    write(ctx, "@Shop helper keep this", reply_to: before.message_id)
    assert group_says(ctx) =~ "I did not hear that message"
    write(ctx, "@Shop helper keep")
    assert group_says(ctx) =~ "I did not hear that message"
    write(ctx, "Parcels leave at noon", as: @omar)
    parcels = ctx.chat |> events() |> List.last()
    write(ctx, "/keep", reply_to: parcels.message_id)
    assert group_says(ctx) == "I keep it for the notes."
    write(ctx, "/keep Letters leave at ten")

    run_source!(source)
    assert texts(ctx) == ["Letters leave at ten", "Parcels leave at noon"]
  end

  test "keeps every message of everybody when it says so, and never a link code", ctx do
    source = told!(ctx, keeps: :all, whose: :everybody)
    write(ctx, "Parcels leave at noon", as: @omar)
    {:ok, row} = make_code(ctx.chat, ctx.admin, ctx.admin)
    write(ctx, "@Shop helper " <> row.__metadata__.code)

    run_source!(source)
    assert texts(ctx) == ["Parcels leave at noon"]
  end

  test "keeps the pages behind the links people post, each once", ctx do
    source = told!(ctx, keeps: :links)
    serve_page("<html><head><title>Hours</title></head><body><p>Open at nine.</p></body></html>")
    write(ctx, "See https://docs.example.com/hours, and http://plain.example.com")
    write(ctx, "Again: https://docs.example.com/hours.")

    assert %{last_run: %{"found" => 1, "kept" => 1}} = run_source!(source)
    assert [text] = texts(ctx)
    assert text =~ "Open at nine."
  end

  test "another choice of what is kept has the room told again before anything is", ctx do
    source = told!(ctx)
    {:ok, source} = Scope.update(source, :edit, %{keeps: :all}, ctx.admin)
    assert source.told_at == nil
    write(ctx, "Not kept yet")
    run_source!(source)
    drain()
    assert group_says(ctx) =~ "every message I can read here"
    write(ctx, "Kept now")
    run_source!(reload(source))
    assert texts(ctx) == ["Kept now"]
  end

  test "whoever asks to be forgotten takes the notes of what they wrote along", ctx do
    source = told!(ctx, keeps: :all, whose: :everybody)
    write(ctx, "I am often late", as: @omar)
    write(ctx, "Parcels leave at noon")
    run_source!(source)
    assert texts(ctx) == ["I am often late", "Parcels leave at noon"]

    write(ctx, "@Shop helper forget me", as: @omar)
    assert texts(ctx) == ["Parcels leave at noon"]
    captures = Ash.read!(KnowledgeCapture, tenant: ctx.site.id, authorize?: false)
    refute inspect(Enum.map(captures, & &1.input)) =~ "often late"

    run_source!(source)
    assert texts(ctx) == ["Parcels leave at noon"]
  end

  test "is added for a room where a bot or a team lives, by who may read the chats, for a memory others read",
       ctx do
    nobody_here = {:room_id, "No team and no bot lives in this room, or you may not read it."}
    assert refusal(try_add(ctx, %{})) == {:room_id, "Pick a room."}
    assert refusal(try_add(ctx, %{room_id: ctx.group.id})) == nobody_here

    room = lives!(ctx)
    [private | _group] = rooms(ctx.chat)
    assert refusal(try_add(ctx, %{room_id: private.id})) == nobody_here

    writer =
      create_user_with_permissions!(["admin:dashboard:automation:knowledge:write"],
        site_id: ctx.site.id
      )

    assert {:error, _not_a_chat_they_read} = try_add(ctx, %{room_id: room.id}, writer)

    mine = memory!(ctx.site, kind: :personal, actor: ctx.admin)

    assert {:memory_id, "A chat room goes into" <> _why} =
             refusal(try_add(ctx, %{room_id: room.id, memory_id: mine.id}))

    assert {:ok, _source} = try_add(ctx, %{room_id: room.id})

    assert {:room_id, "This memory already follows that room."} =
             refusal(try_add(ctx, %{room_id: room.id}))

    master = AdminSite.acting(create_user_with_permissions!(["*"], site_id: nil), ctx.site.id)
    shared = memory!(ctx.site, kind: :shared)
    assert {:ok, _source} = try_add(ctx, %{room_id: room.id, memory_id: shared.id}, master)
  end

  test "a keep is told from words that only begin like it" do
    assert ChatRoom.marked("keep: the shop is closed") == "the shop is closed"
    assert ChatRoom.marked("Keep this") == :answered
    assert ChatRoom.marked("/keep") == :answered
    assert ChatRoom.marked("keeper of the keys") == nil
    assert ChatRoom.marked("please keep it") == nil
  end
end
