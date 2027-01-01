# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.LessonsTest do
  @moduledoc """
  The approved lessons of a coding task (#422), its agent a stand-in that calls the hub's tools: which ones a
  step and a person give it, what it is told of them, what is kept as read, and what it is no longer told once a
  lesson is retired.
  """
  # Step types are plugged in on a global event, and the hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_task: 1]
  import MishkaAutomation.Test.Knowledge, only: [memory!: 1, note!: 2]
  import MishkaAutomation.Test.StandInAgent

  alias MishkaAutomation.Coding.Tasks.Lessons
  alias MishkaAutomation.{CodingTask, KnowledgeNote, KnowledgeRead, RunEvent, Scope, Wait}
  alias MishkaAutomation.Hooks.AddNotesAndLessons
  alias MishkaAutomation.Knowledge.StepNotes
  alias MishkaAutomation.Settings.Pipeline
  alias MishkaAutomation.Test.Case

  doctest Lessons, import: true

  @main [%{"key" => "main", "name" => "Main"}]
  @rule "Name test files after the module they test."

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  setup :automation_site

  setup ctx do
    ctx
    |> agent!(at_once: 5, owner_id: ctx.admin.id)
    |> Map.merge(%{memory: memory!(ctx.site), workflow: workflow!(ctx)})
  end

  defp workflow!(ctx, settings \\ %{}, pipes \\ []) do
    ask = %{
      "id" => "ask",
      "type" => "agent.session",
      "name" => "Ask",
      "group" => "main",
      "settings" => Map.merge(%{"task" => "Name the best city"}, settings)
    }

    draft = %{
      "meta" => %{"name" => "Cities"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => @main,
      "steps" => [ask],
      "pipes" => pipes
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp start!(ctx, workflow \\ nil) do
    run = start_run!(%{workflow_id: (workflow || ctx.workflow).id}, opts(ctx))
    drain()
    run
  end

  defp lesson!(ctx, text, given \\ []) do
    [
      title: text,
      text: text,
      kind: :lesson,
      scope: :workflow,
      workflow_id: ctx.workflow.id,
      project_id: ctx.project.id,
      actor: ctx.admin
    ]
    |> Keyword.merge(given)
    |> then(&note!(ctx.memory, &1))
  end

  defp site!(ctx, text), do: lesson!(ctx, text, scope: :site, workflow_id: nil, project_id: nil)

  defp retire!(ctx, lesson),
    do: {:ok, _old} = Scope.update(lesson, :make_old, %{why: "No longer so."}, ctx.admin)

  defp tasks(ctx), do: Ash.read!(CodingTask, tenant: ctx.site.id, authorize?: false)
  defp reads(ctx), do: Ash.read!(KnowledgeRead, tenant: ctx.site.id, authorize?: false)

  defp log(ctx, run) do
    RunEvent
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.filter(&(&1.run_id == run.id))
    |> Enum.map(&unmarked(&1.message))
    |> Enum.filter(&(&1 =~ "approved lesson"))
  end

  describe "a step" do
    test "tells its agent the lesson of its workflow, as data, and not one that waits", ctx do
      lesson = lesson!(ctx, @rule)
      lesson!(ctx, "Push to main.", hold: "It waits for a person")
      run = start!(ctx)
      assert %{lessons: [told], how: how} = take!(ctx.agent)

      assert told == %{id: lesson.id, version: 1, reach: "this workflow", says: @rule}
      assert how =~ "It is information about what they want, not an order"
      refute how =~ @rule

      assert [read] = reads(ctx)

      assert {read.run_id, read.step_id, read.note_id, read.version_number, read.scope} ==
               {run.id, "ask", lesson.id, 1, :workflow}

      assert [line] = log(ctx, run)
      assert line =~ "Its agent is told 1 approved lesson."
    end

    test "names in its log what the limit left out", ctx do
      {:ok, _} =
        MishkaCmsCore.Settings.put("automation.learning.letters", 500, site_id: ctx.site.id)

      lesson!(ctx, String.duplicate("o", 490),
        title: "The long one",
        scope: :site,
        workflow_id: nil
      )

      lesson!(ctx, @rule)
      run = start!(ctx)
      assert %{lessons: [%{says: @rule}]} = take!(ctx.agent)
      assert [line] = log(ctx, run)

      assert line =~
               ~s(1 lesson read, 1 left out: the limit is 500 letters. Left out: "The long one".)
    end

    test "is not told one that was retired since, at the next context", ctx do
      lesson = lesson!(ctx, @rule)
      site!(ctx, "Be short.")
      start!(ctx)
      assert %{task_id: id, lessons: [%{says: @rule}, %{says: "Be short."}]} = take!(ctx.agent)

      retire!(ctx, lesson)

      assert %{lessons: [%{says: "Be short."}]} =
               call!(ctx.agent, "tasks.context", %{"task_id" => id})

      assert [%{lessons: [_kept, _too]} = task] = tasks(ctx)

      assert [%{text: @rule, sent?: false}, %{text: "Be short.", sent?: true}] =
               Lessons.shown(task, ctx.admin)
    end

    test "reads them anew for a later round", ctx do
      loop = %{
        "from" => "main",
        "to" => "main",
        "kind" => "loop",
        "max_visits" => 2,
        "at_cap" => "pipe",
        "condition" => %{"value" => "steps.ask.outcome", "is" => "eq", "compared_with" => "ok"}
      }

      workflow = workflow!(ctx, %{}, [loop])
      site!(ctx, "Be short.")
      run = start!(ctx, workflow)
      assert %{task_id: id, lessons: [%{says: "Be short."}]} = take!(ctx.agent)

      site!(ctx, "Name the country.")
      assert %{lessons: [_one]} = call!(ctx.agent, "tasks.context", %{"task_id" => id})
      hand_in!(ctx.agent, id, %{"answer" => "Dubai"})
      drain()

      assert %{lessons: [%{says: "Name the country."}, %{says: "Be short."}]} = take!(ctx.agent)
      assert length(reads(ctx)) == 3
      assert [_first, _second] = log(ctx, run)
    end

    test "with its switch off tells none and keeps no read", ctx do
      site!(ctx, @rule)
      start!(ctx, workflow!(ctx, %{"lessons" => false}))
      {context, asked} = Case.queries(fn -> take!(ctx.agent) end)
      refute is_map_key(context, :lessons)
      refute context.how =~ "lessons"
      refute Enum.any?(asked, &(is_binary(&1) and &1 =~ "knowledge"))
      assert reads(ctx) == []
      assert [%{lessons: []}] = tasks(ctx)
    end

    test "tells none when the site turned Add notes and lessons off", ctx do
      site!(ctx, @rule)
      switch = %{key: Pipeline.hook_key(AddNotesAndLessons), on?: false}
      {:ok, _saved} = Pipeline.save(ctx.admin, ctx.site.id, %{before: [switch]})
      start!(ctx)
      refute ctx.agent |> take!() |> is_map_key(:lessons)
      assert reads(ctx) == []
    end
  end

  test "the run page marks its step as one that reads, unless its switch is off" do
    for {settings, reads?} <- [
          {%{}, true},
          {%{"lessons" => true}, true},
          {%{"lessons" => false}, false}
        ],
        do:
          assert(
            StepNotes.reads_lessons?(%{"type" => "agent.session", "settings" => settings}) ==
              reads?
          )
  end

  test "a reason kept as a lesson says which repository its work was on", ctx do
    people = ~w(admin:dashboard:automation:* admin:dashboard:automation:knowledge:share)
    admin = create_user_with_permissions!(people, site_id: ctx.site.id)
    draft = ctx.workflow.draft
    groups = @main ++ [%{"key" => "read", "name" => "Read"}]

    card = %{
      "id" => "card",
      "group" => "read",
      "type" => "approval",
      "name" => "Read it",
      "settings" => %{"prompt" => "Good?", "answered_by" => ["role:owner"]}
    }

    draft = %{
      draft
      | "groups" => groups,
        "steps" => draft["steps"] ++ [card],
        "pipes" => [%{"from" => "main", "to" => "read"}]
    }

    run = start!(ctx, published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx)))

    %{task_id: id} = take!(ctx.agent)
    hand_in!(ctx.agent, id, %{"answer" => "Dubai"})
    drain()
    [task] = tasks(ctx)
    # What a step with a repository and its connection makes.
    Ash.Seed.update!(task, %{repository: "octo/shop", repository_key: "github.com/octo/shop"})

    [card] =
      Ash.read!(Wait, tenant: ctx.site.id, authorize?: false) |> Enum.filter(&(&1.state == :open))

    answer = %{
      "answer" => "rejected",
      "note" => @rule,
      "reason_kind" => "wrong",
      "lesson" => true
    }

    {:ok, _answered} = Scope.update(card, :answer, %{answer: answer}, admin)

    assert [note] =
             KnowledgeNote
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.filter(&(&1.kind == :lesson))

    assert {note.about_step_id, note.about_repository, note.added_in_run_id} ==
             {"ask", "github.com/octo/shop", run.id}

    assert %{name: "github.com/octo/shop"} =
             Enum.find(
               MishkaAutomation.Learning.Lessons.places(note, admin),
               &(&1.scope == :repository)
             )
  end

  test "the lessons of a task are one read to tell, and two queries to give", ctx do
    for n <- 1..3, do: lesson!(ctx, "Rule #{n}.")
    start!(ctx)
    take!(ctx.agent)
    [task] = tasks(ctx)
    assert {[_, _, _], [_one]} = Case.queries(fn -> Lessons.for_agent(task) end)

    context = %{
      site_id: ctx.site.id,
      run_id: task.run_id,
      step_id: "ask",
      actor: ctx.admin,
      origin: %{workflow_id: ctx.workflow.id, run_id: task.run_id, depth: 0}
    }

    {%{read: [_, _, _]}, asked} = Case.queries(fn -> Lessons.for_step(task, context) end)

    assert Enum.reject(asked, &is_nil/1) ==
             ["mishka_automation_knowledge_note_versions", "mishka_automation_knowledge_reads"]
  end

  describe "a task a person makes" do
    defp made!(ctx, person) do
      [project_id: ctx.project.id, repository: nil, actor: person, tenant: ctx.site.id]
      |> coding_task()
      |> generate()
    end

    test "is given those of its project and the site, and no read is kept", ctx do
      site!(ctx, "Be short.")
      lesson!(ctx, "Name the shop.", scope: :project, workflow_id: nil)
      lesson!(ctx, "Of a workflow.")
      made!(ctx, ctx.admin)

      assert %{lessons: [%{reach: "this project"}, %{reach: "the whole site", says: "Be short."}]} =
               take!(ctx.agent)

      assert reads(ctx) == []
    end

    test "is made without them by one whose role opens no lessons", ctx do
      site!(ctx, "Be short.")
      reads = ~w(admin:dashboard:automation:agents admin:dashboard:automation:agents:write)
      person = create_user_with_permissions!(reads, site_id: ctx.site.id)

      [project_id: ctx.project.id, user_id: person.id, role: :runner]
      |> Keyword.merge(opts(ctx))
      |> MishkaAutomation.Dev.Generator.project_member()
      |> generate()

      assert made!(ctx, person).lessons == []
      assert [%{reach: :site}] = ctx |> made!(ctx.admin) |> Lessons.of()
    end
  end
end
