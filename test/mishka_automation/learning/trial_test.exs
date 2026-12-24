# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.TrialTest do
  @moduledoc """
  A proposed lesson tried on the examples of its workflow (#338), over real runs of the suite whose
  model is a stand-in: what the model is sent with it and without it, what is told of it, and when a
  lesson has no trial.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, only: [last_run: 1, tried!: 1]
  import MishkaAutomation.Test.Knowledge, only: [decide_share: 4, share_request: 1]
  import MishkaAutomation.Test.Titles, only: [answers!: 3, ready!: 1, titles!: 3]

  alias MishkaAutomation.{EvalRun, EvalSuite, Knowledge, KnowledgeNote, Test}
  alias MishkaAutomation.Learning.{Lessons, Trial}

  @text "Never write a title longer than two words."

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    ctx = ready!(ctx)
    {workflow, suite} = titles!(ctx, "Titles", 12)
    Map.merge(ctx, %{workflow: workflow, suite: suite, lesson: lesson!(ctx, workflow)})
  end

  # What the night leaves (`MishkaAutomation.Learning.ProposalsTest` proves it from real answers).
  defp lesson!(ctx, workflow, text \\ @text) do
    given = %{
      memory_id: Test.Knowledge.memory!(ctx.site).id,
      workflow_id: workflow.id,
      title: text,
      text: text,
      source: "From 2 answers people refused or sent back",
      about_workflow_id: workflow.id,
      about_step_id: "write",
      about_ask_id: "ask"
    }

    KnowledgeNote
    |> Ash.Changeset.for_create(:learn, given, tenant: ctx.site.id, authorize?: false)
    |> Ash.create!()
  end

  defp due, do: Trial.due(DateTime.utc_now())

  defp asked(ctx),
    do: Ash.get!(EvalSuite, ctx.suite.id, tenant: ctx.site.id, authorize?: false).asked_for

  defp told(ctx, lesson \\ nil) do
    lesson = lesson || ctx.lesson
    Trial.of([lesson.id], ctx.site.id)[lesson.id]
  end

  defp suite!(ctx, given) do
    ctx.suite
    |> Ash.Changeset.for_update(:configure, given, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()
  end

  test "the examples are asked with the lesson beside the answers of now, once", ctx do
    test = self()

    # Without the lesson the title is long for three mugs; with it none is.
    answers!(ctx, 24, fn asked ->
      send(test, {:sent, asked =~ @text})
      not (asked =~ @text) and asked =~ ~r/mug [123]\b/
    end)

    due()
    run = tried!(ctx.suite)
    assert %{why: "lesson", state: :apart} = run

    sent = for _call <- 1..24, do: assert_received({:sent, _with?})
    assert Enum.frequencies(sent) == %{{:sent, true} => 12, {:sent, false} => 12}

    assert %{line: line, run_id: run_id, suite_id: suite_id} = told(ctx)
    assert {run_id, suite_id} == {run.id, ctx.suite.id}
    assert unmarked(line) =~ "With it: 9 answers are as good. 3 are better."

    due()
    assert last_run(ctx.suite).id == run.id
    assert asked(ctx) in [nil, %{}]
  end

  test "a trial leaves the suite's own result and the lesson's state alone", ctx do
    answers!(ctx, 24, fn _asked -> false end)
    due()
    tried!(ctx.suite)

    assert %{state: :needs_approval} =
             Ash.get!(KnowledgeNote, ctx.lesson.id, tenant: ctx.site.id, authorize?: false)

    assert Ash.load!(ctx.lesson, :runs_read, tenant: ctx.site.id, authorize?: false).runs_read ==
             0

    [row] = Lessons.rows(ctx.admin, :proposed)
    assert unmarked(row.tried.line) =~ "12 answers are as good."
    assert row.tried.cost
  end

  test "two lessons of a workflow take their turns, the older first", ctx do
    second = lesson!(ctx, ctx.workflow, "Name the mug.")
    due()
    assert %{"lesson" => %{"note_id" => id}} = asked(ctx)
    assert id == ctx.lesson.id
    due()
    assert asked(ctx)["lesson"]["note_id"] == ctx.lesson.id

    answers!(ctx, 24, fn _asked -> false end)
    tried!(ctx.suite)
    due()
    assert asked(ctx)["lesson"]["note_id"] == second.id
  end

  test "what a person asked keeps its turn", ctx do
    {:ok, _asked} = MishkaAutomation.Scope.update(ctx.suite, :ask, %{}, ctx.admin)
    due()
    refute asked(ctx)["lesson"]
  end

  test "a suite that runs by hand only is not asked", ctx do
    suite!(ctx, %{runs_on: :hand})
    due()
    refute asked(ctx)["lesson"]
  end

  # Each of these alone keeps a lesson from asking a model: the suite is ready, and takes the next one.
  test "a lesson a day old, or kept by hand, or from before it named its workflow, asks no model",
       ctx do
    now = DateTime.utc_now()
    Trial.due(DateTime.add(now, 25, :hour))
    refute asked(ctx)["lesson"]

    for {field, value} <- [
          inserted_at: DateTime.add(now, -25, :hour),
          about_workflow_id: nil,
          from_card_id: card!(ctx).id
        ] do
      was = Map.fetch!(ctx.lesson, field)
      Ash.Seed.update!(ctx.lesson, %{field => value})
      due()
      refute asked(ctx)["lesson"], "with #{field} it is not tried"
      Ash.Seed.update!(%{ctx.lesson | field => value}, %{field => was})
    end

    due()
    assert asked(ctx)["lesson"]["note_id"] == ctx.lesson.id
  end

  defp card!(ctx) do
    MishkaAutomation.Wait
    |> Ash.Seed.seed!(
      %{site_id: ctx.site.id, step_id: "ask", kind: :decision, state: :answered},
      tenant: ctx.site.id
    )
  end

  test "a decided lesson has no trial", ctx do
    {:ok, _request} = ctx.lesson |> share_request() |> decide_share("approved", ctx.admin, [])
    due()
    refute asked(ctx)["lesson"]
  end

  test "a workflow with no example has none, and its lesson says nothing of one", ctx do
    workflow =
      published_workflow!(
        %{project_id: ctx.project.id, draft: Test.Titles.draft("No examples")},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    lesson = lesson!(ctx, workflow)
    assert Trial.ask(lesson) == :none
    assert told(ctx, lesson) == nil
  end

  test "it says it runs, or that it could not be tried", ctx do
    due()

    engine = [tenant: ctx.site.id, authorize?: false]
    given = %{suite_id: ctx.suite.id, why: "lesson", asked_for: asked(ctx), cases: 12}
    run = EvalRun |> Ash.Changeset.for_create(:begin, given, engine) |> Ash.create!()
    assert %{line: nil, run_id: run_id} = told(ctx)
    assert run_id == run.id

    run |> Ash.Changeset.for_update(:fail, %{failure: "No model."}, engine) |> Ash.update!()
    assert %{line: "It could not be tried on the examples."} = told(ctx)
  end
end
