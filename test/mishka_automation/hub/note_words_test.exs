# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.NoteWordsTest do
  @moduledoc """
  A note's words in the answers of the hub's tools (`MishkaAutomation.Knowledge.AgentWords`): a note
  that waits is told by its title and its state on every read that reaches it, any other note's text
  goes out with the line that it is data.
  """
  # The settings cache and the hub's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.HubTools

  import MishkaAutomation.Test.HubLua, only: [caller: 3, lua_eval: 2]
  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1]

  alias MishkaAutomation.{Knowledge, KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomation.Knowledge.AgentWords

  @words "Every desk opens at nine."
  @summary "The hours of the desk."
  @permissions [
    "admin:dashboard:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:share"
  ]

  # Each read that reaches a note, with what it takes to reach the note's words.
  @reads [
    {"automation:knowledge_note:list", %{}},
    {"automation:knowledge_note:list", %{"include" => ["versions"]}},
    {"automation:knowledge_note:list", %{"include" => ["current_version"]}},
    {"automation:knowledge_note:list", %{"fields" => ["summary"]}},
    {"automation:knowledge_note:board", %{"include" => ["versions"]}},
    {"automation:knowledge_note:with_archived", %{"include" => ["versions"]}},
    {"automation:knowledge_note_version:of_note", %{}},
    {"automation:knowledge_memory:read", %{"include" => ["notes", "notes.versions"]}},
    {"automation:knowledge_share_request:of_note", %{"include" => ["note", "note.versions"]}}
  ]

  setup do
    people = people!(@permissions)
    {:ok, memory} = Knowledge.site_memory(people.site.id)
    Map.put(people, :memory, memory)
  end

  defp hub(user, ctx, opts \\ []),
    do: caller(user, ctx.site.id, Keyword.merge([client_name: "Claude Code"], opts))

  defp note(ctx, opts \\ []) do
    note!(
      ctx.memory,
      Keyword.merge(
        [title: "Desk hours", text: @words, summary: @summary, actor: ctx.admin],
        opts
      )
    )
  end

  defp waiting(ctx, opts \\ []), do: note(ctx, [hold: "A person looks first."] ++ opts)

  defp done(note, :archive, ctx), do: Ash.destroy(note, scope(:archive, ctx))

  defp done(note, action, ctx) do
    {:ok, _note} = Ash.update(note, %{}, scope(action, ctx))
    :ok
  end

  defp scope(action, ctx), do: [action: action, actor: ctx.admin, tenant: ctx.site.id]

  defp input("automation:knowledge_note:with_archived", args, note),
    do: Map.put(args, "id", note.id)

  defp input(tool, args, note)
       when tool in [
              "automation:knowledge_note_version:of_note",
              "automation:knowledge_share_request:of_note"
            ],
       do: Map.put(args, "input", %{"note_id" => note.id})

  defp input(_tool, args, _note), do: args

  defp read(user, ctx, {tool, args}, note),
    do: user |> hub(ctx) |> call_tool(tool, input(tool, args, note)) |> assert_allowed()

  describe "a note that waits for a person" do
    for {{tool, args}, place} <- Enum.with_index(@reads) do
      test "is told without its words by #{tool} with #{inspect(args)}", ctx do
        note = waiting(ctx)
        assert note.state == :needs_approval
        said = ctx.admin |> read(ctx, Enum.at(@reads, unquote(place)), note) |> JSON.encode!()

        assert said =~ note.id
        refute said =~ @words
        refute said =~ @summary
        refute said =~ AgentWords.data_note()
      end
    end

    test "keeps its title and its state, and says why its text is not there", ctx do
      waiting(ctx)

      for user <- [ctx.admin, ctx.master] do
        assert %{"records" => [%{"title" => "Desk hours", "state" => "needs_approval"} = told]} =
                 read(user, ctx, Enum.at(@reads, 1), nil)

        assert [%{"text" => text, "number" => 1}] = told["versions"]
        assert text == AgentWords.waiting_text()
      end
    end

    test "stays so when it is archived or marked old, and is read once a person let it be found",
         ctx do
      reads = &(ctx.admin |> read(ctx, {"automation:knowledge_note_version:of_note", %{}}, &1))

      for action <- [:make_old, :archive] do
        note = waiting(ctx)
        :ok = done(note, action, ctx)

        assert %{"records" => [%{"text" => text}]} = reads.(note)
        assert text == AgentWords.waiting_text()
      end

      note = waiting(ctx)

      :ok = done(note, :approve, ctx)

      assert %{"records" => [%{"text" => @words}]} = reads.(note)
    end

    test "is told so to a script too, and by the answer of a change", ctx do
      note = waiting(ctx)
      caller = hub(ctx.admin, ctx, read_only: false)

      code = """
      local found = cms.automation.knowledge_note.list({include = {"versions"}})
      return found.records[1].versions[1].text
      """

      assert %{"status" => "ok", "result" => text} = lua_eval(caller, code)
      assert text == AgentWords.waiting_text()

      {:ok, _set} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(
          ctx.master,
          ctx.site.id,
          MishkaAutomation.Tools.of("automation:knowledge_note:make_old"),
          :alone
        )

      changed =
        caller
        |> call_tool("automation:knowledge_note:make_old", %{"id" => note.id})
        |> assert_allowed()

      assert %{"title" => "Desk hours", "state" => "old"} = changed
      refute JSON.encode!(changed) =~ @summary
    end
  end

  describe "a note that is found" do
    for {{tool, args}, place} <- Enum.with_index(@reads), args != %{} or tool =~ "version" do
      test "goes out with its words, as data, by #{tool} with #{inspect(args)}", ctx do
        note = note(ctx)
        assert note.state == :fresh

        answer = read(ctx.admin, ctx, Enum.at(@reads, unquote(place)), note)

        case tool = elem(Enum.at(@reads, unquote(place)), 0) do
          "automation:knowledge_share_request:of_note" ->
            assert answer["records"] == []

          _reads_notes ->
            assert JSON.encode!(answer) =~ @summary, tool
            assert answer["note"] =~ AgentWords.data_note()
        end
      end
    end

    test "stands beside one that waits, one query more for both", ctx do
      note = note(ctx)
      held = waiting(ctx, title: "Held")

      answer = read(ctx.admin, ctx, Enum.at(@reads, 1), nil)

      texts =
        for %{"id" => id, "versions" => [%{"text" => text}]} <- answer["records"], do: {id, text}

      assert Map.new(texts) == %{note.id => @words, held.id => AgentWords.waiting_text()}
      assert answer["note"] =~ AgentWords.data_note()
    end

    test "its pieces go out as data too", ctx do
      note(ctx)
      index!(ctx.site)

      answer =
        read(ctx.admin, ctx, {"automation:knowledge_item:list", %{"include" => ["pieces"]}}, nil)

      assert JSON.encode!(answer["records"]) =~ @words
      assert answer["note"] =~ AgentWords.data_note()
    end
  end

  test "an answer with no note's words says nothing of them, with no query", ctx do
    note(ctx)
    answer = read(ctx.admin, ctx, {"automation:knowledge_memory:read", %{}}, nil)
    refute JSON.encode!(answer) =~ AgentWords.data_note()

    memory = %{"id" => ctx.memory.id, "name" => "Site memory"}
    assert AgentWords.shown([memory], MishkaAutomation.KnowledgeMemory, true) == {[memory], false}
  end

  test "a new field of a note is given a place: with its words, or told of one that waits" do
    told = %{
      KnowledgeNote =>
        ~w(title source language step_id held_reason old_reason about_step_id about_ask_id about_repository writer_model),
      KnowledgeNoteVersion => []
    }

    for {resource, told} <- told do
      strings =
        for %{type: Ash.Type.String, name: name} <- Ash.Resource.Info.public_attributes(resource),
            do: to_string(name)

      assert Enum.sort(strings) == Enum.sort(told ++ AgentWords.words(resource))
    end
  end
end
