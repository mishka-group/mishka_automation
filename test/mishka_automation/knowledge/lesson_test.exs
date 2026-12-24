# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.LessonTest do
  @moduledoc """
  "Keep this as a lesson" (#315): the reason of a rejection, or of a draft sent back, becomes a
  note that waits for a person, once a card, with where it came from; no reason, no switch, a
  short reason or a card that no workflow's own run asked makes none; no step reads it before a
  person approves it, and then only where it reaches.
  """
  # Runs go through the job queue, and the hooks are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{
    Knowledge,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeNoteVersion,
    KnowledgeShareRequest,
    Run,
    Scope,
    Wait
  }

  alias MishkaAutomation.Knowledge.Lesson

  doctest MishkaAutomation.Knowledge.Lesson

  @reason "Every version number needs a link to the changelog."

  defmodule Refuse do
    @moduledoc false
    def call(data), do: {:reply, %{data | refuse: "Not in this memory."}}
  end

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)

    person =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:write"],
        site_id: ctx.site.id
      )

    %{person: person, memory: project_memory(ctx.site, ctx.project)}
  end

  defp project_memory(site, project) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :project and project_id == ^project.id)
    |> Ash.read_one!(tenant: site.id, authorize?: false)
  end

  defp ask(id \\ "ask"),
    do: %{
      "id" => id,
      "group" => "g",
      "type" => "approval",
      "name" => "Read the draft",
      "settings" => %{"prompt" => "Publish it?", "answered_by" => ["role:publisher"]}
    }

  defp search,
    do: %{
      "id" => "find",
      "group" => "g",
      "type" => "knowledge.search",
      "name" => "Find",
      "settings" => %{"query" => "changelog version number"}
    }

  defp workflow!(ctx, steps, attrs \\ []) do
    draft =
      %{
        "meta" => %{"name" => "Posts #{System.unique_integer([:positive])}"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => steps
      }
      |> Map.merge(attrs[:draft] || %{})

    published_workflow!(
      %{project_id: attrs[:project_id] || ctx.project.id, draft: draft},
      actor: attrs[:actor] || ctx.person,
      tenant: attrs[:tenant] || ctx.site.id
    )
  end

  # A step that reads Knowledge, then a person who judges what came of it, whatever it found.
  defp read_then_ask!(ctx) do
    pipes = for on <- ["found", "nothing"], do: %{"from" => "read", "to" => "g", "on" => on}
    groups = for key <- ["read", "g"], do: %{"key" => key, "name" => key}

    workflow!(ctx, [Map.put(search(), "group", "read"), ask()],
      draft: %{"groups" => groups, "pipes" => pipes}
    )
  end

  defp run!(workflow, actor) do
    run = start_run!(%{workflow_id: workflow.id}, actor: actor, tenant: workflow.site_id)
    drain()
    Ash.get!(Run, run.id, tenant: workflow.site_id, authorize?: false)
  end

  defp card(run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(tenant: run.site_id, authorize?: false)
  end

  defp card!(ctx, attrs \\ []) do
    run = ctx |> workflow!([ask()], attrs) |> run!(ctx.person)
    {run, card(run)}
  end

  defp answer!(card, answer, actor) do
    {:ok, answered} = Scope.update(card, :answer, %{answer: answer}, actor)
    answered
  end

  defp reject(attrs \\ %{}),
    do:
      Map.merge(
        %{
          "answer" => "rejected",
          "note" => @reason,
          "reason_kind" => "wrong",
          "lesson" => true
        },
        attrs
      )

  defp lessons(site) do
    KnowledgeNote
    |> Ash.Query.filter(kind == :lesson)
    |> Ash.read!(tenant: site.id, authorize?: false)
  end

  defp text(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Map.fetch!(:text)
  end

  defp found(workflow, actor) do
    index!(%{id: workflow.site_id})
    run = run!(workflow, actor)

    for hit <- run.data["steps"]["find"]["output"]["hits"] || [],
        do: hit["note_id"] || hit["title"]
  end

  defp reads?(workflow, actor, note) do
    found = found(workflow, actor)
    note.id in found or note.title in found
  end

  describe "an answer that keeps a lesson" do
    test "makes one waiting note of the workflow, with the run it came from, and asks for the project",
         ctx do
      for {actor, words} <- [
            {ctx.person, @reason},
            {create_user_with_permissions!(["admin:dashboard:*"]), "Name the release it is for."}
          ] do
        {run, card} = card!(ctx)
        answered = answer!(card, reject(%{"note" => "  " <> words <> "\n"}), actor)

        assert answered.then_text == "Stopped. Kept as a lesson. It waits in Knowledge"

        assert Ash.reload!(answered, authorize?: false, tenant: ctx.site.id).then_text ==
                 answered.then_text

        assert [note] = Enum.filter(lessons(ctx.site), &(&1.from_card_id == card.id))

        assert %{
                 state: :needs_approval,
                 scope: :workflow,
                 added_through: :person,
                 held_reason: "A lesson waits for a person."
               } = note

        assert note.title |> unmarked() == "Reviewer said: " <> words
        assert text(note) == words
        assert note.source =~ "Proposed from a rejected draft, run #"
        assert note.source =~ MishkaAutomationWeb.Run.Words.number(run)
        assert {note.workflow_id, note.memory_id} == {run.workflow_id, ctx.memory.id}
        assert {note.added_in_run_id, note.added_by_id} == {run.id, actor.id}

        assert %{origin: :lesson, to_scope: :project, state: :open, why: why, card_id: card_id} =
                 share_request(note)

        assert why == note.source

        assert %Wait{purpose: :share} =
                 Ash.get!(Wait, card_id, tenant: ctx.site.id, authorize?: false)
      end
    end

    test "a draft sent back keeps its words as one too", ctx do
      run = ctx |> read_then_ask!() |> run!(ctx.person)
      changes = %{"answer" => "changes", "back_to" => "find", "note" => @reason, "lesson" => true}
      answered = run |> card() |> answer!(changes, ctx.person)

      assert answered.then_text ==
               "Went back with the words. Kept as a lesson. It waits in Knowledge"

      assert [%{source: source}] = lessons(ctx.site)
      assert source =~ "Proposed from a draft sent back for changes, run #"
    end

    test "a long reason is kept whole, its title cut", ctx do
      {_run, card} = card!(ctx)
      long = String.duplicate("Cite it. ", 40)
      answer!(card, reject(%{"note" => long}), ctx.person)

      assert [note] = lessons(ctx.site)
      assert text(note) == String.trim(long)
      assert String.length(unmarked(note.title)) <= String.length("Reviewer said: ") + 81
      assert String.ends_with?(unmarked(note.title), "…")
    end

    test "the same answer handled again keeps no second note", ctx do
      {_run, card} = card!(ctx)
      answered = answer!(card, reject(), ctx.person)

      log =
        capture_log(fn ->
          assert {:ok, :there} = Lesson.keep(answered, answered.answer, ctx.person)
        end)

      refute log =~ "was not kept"
      assert [note] = lessons(ctx.site)

      assert [_one] =
               KnowledgeShareRequest
               |> Ash.Query.filter(note_id == ^note.id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    test "goes to the memory the workflow keeps its notes in, never to one that cannot hold it",
         ctx do
      shared = memory!(ctx.site, name: "House rules", actor: ctx.admin)
      other = create_project!(%{name: "Other"}, actor: ctx.admin, tenant: ctx.site.id)
      others = project_memory(ctx.site, other)

      for {named, expected} <- [{shared, shared}, {others, ctx.memory}] do
        {_run, card} = card!(ctx, draft: %{"knowledge" => %{"writes" => named.id}})
        answer!(card, reject(), ctx.person)
        assert [note] = Enum.filter(lessons(ctx.site), &(&1.from_card_id == card.id))
        assert note.memory_id == expected.id
      end
    end

    test "a lesson a plugin refuses leaves the answer as it was, and logs none of its words",
         ctx do
      :ok = plug_in(MishkaAutomation.Events.knowledge_note_before_save(), Refuse)
      {run, card} = card!(ctx)

      {answered, log} = with_log(fn -> answer!(card, reject(), ctx.person) end)

      assert answered.then_text == "Stopped. The reason was kept"
      assert lessons(ctx.site) == []
      assert log =~ "The lesson of the card #{card.id} was not kept"
      refute log =~ "changelog"

      drain()
      assert Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false).state == :cancelled
    end
  end

  describe "an answer that keeps none" do
    test "the switch off, a reason under ten letters, an approval: no note, nothing said of one",
         ctx do
      for {answer, said} <- [
            {reject(%{"lesson" => false}), "Stopped. The reason was kept"},
            {Map.delete(reject(), "lesson"), "Stopped. The reason was kept"},
            {reject(%{"note" => " Too long "}), "Stopped. The reason was kept"},
            {%{"answer" => "approved", "lesson" => true}, "The run went on"}
          ] do
        {_run, card} = card!(ctx)
        assert answer!(card, answer, ctx.person).then_text == said
      end

      assert lessons(ctx.site) == []
    end

    test "a sandbox try's card keeps none: no real draft was judged", ctx do
      run =
        start_run!(
          %{workflow_id: workflow!(ctx, [ask()]).id, sandbox: true, ask_people: true},
          actor: ctx.person,
          tenant: ctx.site.id
        )

      drain()
      card = card(run)
      assert card.decision["sandbox_for"] == ctx.person.id

      refute answer!(card, reject(), ctx.person).then_text =~ "lesson"
      assert lessons(ctx.site) == []
    end

    test "costs no query; a kept one reads its run and its memory once", ctx do
      {_run, card} = card!(ctx)

      {_answered, plain} =
        queries(fn -> answer!(card, reject(%{"lesson" => false}), ctx.person) end)

      assert Enum.filter(plain, &knowledge?/1) == []

      {_run, card} = card!(ctx)
      answered = answer!(card, reject(%{"lesson" => false}), ctx.person)
      {:none, none} = queries(fn -> Lesson.keep(answered, answered.answer, ctx.person) end)
      assert none == []

      {{:ok, _note}, kept} =
        queries(fn -> Lesson.keep(answered, reject(), ctx.person) end)

      assert Enum.count(kept, &(&1 == "mishka_automation_runs")) == 1
      assert Enum.count(kept, &(&1 == "mishka_automation_knowledge_notes")) == 1
    end
  end

  defp knowledge?(table), do: String.contains?(table || "", "knowledge")

  describe "who reads it" do
    test "no step before a person approves it, then its own workflow alone", ctx do
      mine = read_then_ask!(ctx)
      other = workflow!(ctx, [search()])
      first = run!(mine, ctx.person)
      first |> card() |> answer!(reject(), ctx.person)
      assert [note] = lessons(ctx.site)

      refute reads?(mine, ctx.person, note)
      refute reads?(other, ctx.person, note)

      assert {:ok, %{state: :approved}} =
               note |> share_request() |> decide_share("approved", ctx.admin, to: "workflow")

      assert [%{state: :fresh, scope: :workflow}] = lessons(ctx.site)
      assert reads?(mine, ctx.person, note)
      refute reads?(other, ctx.person, note)
    end

    test "approved for the project, its other workflows read it; another project's and another site's do not",
         ctx do
      {_run, card} = card!(ctx)
      answer!(card, reject(), ctx.person)
      assert [note] = lessons(ctx.site)

      assert {:ok, %{state: :approved}} =
               note |> share_request() |> decide_share("approved", ctx.admin)

      assert [%{state: :fresh, scope: :project, kind: :lesson}] = lessons(ctx.site)
      assert reads?(workflow!(ctx, [search()]), ctx.person, note)

      docs = create_project!(%{name: "Docs"}, actor: ctx.person, tenant: ctx.site.id)
      refute reads?(workflow!(ctx, [search()], project_id: docs.id), ctx.person, note)

      %{site: site, admin: admin, project: project} = automation_site(%{})
      {:ok, _made} = Knowledge.ensure_memories(site.id)

      elsewhere =
        workflow!(ctx, [search()], project_id: project.id, actor: admin, tenant: site.id)

      refute reads?(elsewhere, admin, note)
    end

    test "kept narrow it stays out, and marked old and fresh again it still waits", ctx do
      {_run, card} = card!(ctx)
      answer!(card, reject(), ctx.person)
      assert [note] = lessons(ctx.site)

      {:ok, old} = Scope.update(note, :make_old, %{why: "Not now"}, ctx.person)
      assert old.state == :old
      {:ok, back} = Scope.update(old, :make_fresh, %{}, ctx.person)
      assert back.state == :needs_approval

      {:ok, edited} =
        Scope.update(
          back,
          :edit,
          %{text: "Every version number links the changelog."},
          ctx.person
        )

      assert edited.state == :needs_approval

      assert {:ok, %{state: :kept_narrow}} =
               note |> share_request() |> decide_share("rejected", ctx.admin, note: "Known.")

      assert [%{state: :needs_approval}] = lessons(ctx.site)
      refute reads?(workflow!(ctx, [search()]), ctx.person, note)
    end
  end
end
