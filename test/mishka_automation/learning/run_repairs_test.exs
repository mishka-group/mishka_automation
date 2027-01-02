# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.RunRepairsTest do
  @moduledoc """
  What a run teaches once it is over (#423): a check that failed and was repaired becomes one lesson that waits, tied to
  its finding, and its run a candidate of the suite. Which runs teach nothing is here too.
  """
  # The engine's jobs are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [memory!: 1, share_request: 1]
  import MishkaAutomation.Test.Lessons

  require Ash.Query

  alias MishkaAutomation.{EvalCandidate, EvalCase, Finding, Knowledge, KnowledgeNote}
  alias MishkaAutomation.Evals.{Candidates, Sealed}
  alias MishkaAutomation.Learning.{Basis, Lessons, RunRepairs, Week}
  alias MishkaAutomation.{LessonReview, ModelJob, Run, Scope, Wait}
  alias MishkaAutomation.Test.{AI, Evals}

  @new %{"does" => "new", "lesson" => "Write two words, no more."}
  @long "A long text about tea"

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx) ++ [fallback: false, models: ["stand-in-small"]])
    Map.merge(ctx, %{stand_in: stand_in, memory: memory!(ctx.site)})
  end

  defp read(of, ctx), do: Ash.read!(of, tenant: ctx.site.id, authorize?: false)

  defp note(id, ctx),
    do: Ash.get!(KnowledgeNote, id, action: :engine_read, tenant: ctx.site.id, authorize?: false)

  defp findings(ctx, actor \\ nil) do
    actor = actor || ctx.admin

    Finding
    |> Ash.Query.for_read(
      Scope.action(actor, :rows),
      %{seen: :any},
      Scope.opts(actor, ctx.site.id)
    )
    |> Ash.read!(page: false)
  end

  defp master!,
    do:
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:write"],
        site_id: nil
      )

  defp learned!(ctx, opts \\ []) do
    {run, workflow} = repaired_run!(ctx, opts)
    says!(ctx.stand_in, @new)
    assert [%{came: :new, state: :done} = review] = taught!(run)
    %{run: run, workflow: workflow, review: review, note: note(review.note_id, ctx)}
  end

  defp no_model!(ctx),
    do:
      for(
        job <- read(ModelJob, ctx),
        do: Ash.destroy!(job, action: :clear, tenant: ctx.site.id, authorize?: false)
      )

  # The text the writer was asked with, and that it was the only question since the run's own.
  defp asked(ctx) do
    port = ctx.stand_in.port
    assert_received {:ai_stand_in, ^port, request}
    request
  end

  defp nobody_asked!(ctx) do
    port = ctx.stand_in.port
    refute_received {:ai_stand_in, ^port, _request}
  end

  describe "a repaired check of a run" do
    test "becomes one lesson that waits for its step, with the run as its evidence", ctx do
      {run, _workflow} = repaired_run!(ctx)
      assert run.state == :succeeded
      assert read(LessonReview, ctx) == []
      for _round <- 1..2, do: asked(ctx)
      nobody_asked!(ctx)

      says!(ctx.stand_in, @new)
      assert [review] = taught!(run)
      assert %{kind: :check, step_id: "write", check: "rule.length", came: :new} = review

      assert %{state: :needs_approval, about_step_id: "write"} =
               lesson = note(review.note_id, ctx)

      assert %{state: :open} = share_request(lesson)

      sent = JSON.encode!(asked(ctx).body)
      assert sent =~ @long
      assert sent =~ "Green tea"

      assert [evidence] = evidence(lesson |> Map.take([:site_id]) |> Map.put(:note_id, lesson.id))

      assert %{kind: :check, failed_round: 1, passed_round: 2, outside: false} = evidence
      assert evidence.run_id == run.id
      refute inspect(evidence) =~ @long
    end

    test "leads from its finding to the lesson and back, ten findings in one read", ctx do
      %{note: %{id: id} = lesson} = learned!(ctx)
      assert [finding] = findings(ctx)
      assert finding.lesson_id == id
      assert %{id: ^id, tab: :proposed} = Basis.of_findings([finding], ctx.admin)[finding.id]

      many = for n <- 1..10, do: %{id: n, lesson_id: id}
      {lessons, reads} = queries(fn -> Basis.of_findings(many, ctx.admin) end)
      assert map_size(lessons) == 10
      assert [_one_read] = reads

      assert {%{}, []} =
               queries(fn -> Basis.of_findings([%{id: 1, lesson_id: nil}], ctx.admin) end)

      assert %{results: [%{id: back}], count: 1} =
               Basis.findings(lesson, ctx.admin, limit: 5, count: true)

      assert back == finding.id
    end

    test "is read by a master of every site, and by nobody of another one", ctx do
      %{note: %{id: id}, run: run} = learned!(ctx)
      master = master!()
      [finding] = findings(ctx, master)

      assert %{site_id: site_id, tab: :proposed} =
               Basis.of_findings([finding], master)[finding.id]

      assert site_id == ctx.site.id
      assert [%{run_id: run_id, site: %{name: _name}}] = Basis.reviews(%{}, master, []).results
      assert run_id == run.id

      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert Basis.of_findings([%{id: finding.id, lesson_id: id}], stranger) == %{}
      assert Basis.reviews(%{run_id: run.id}, stranger, []).results == []
    end

    test "met again adds to what the lesson rests on and proposes nothing more", ctx do
      %{workflow: workflow, note: lesson} = learned!(ctx)
      {again, _workflow} = repaired_run!(ctx, workflow: workflow)
      assert [%{came: :same, note_id: id}] = taught!(again)
      assert id == lesson.id

      assert [_first, newest] = evidence(%{note_id: id, site_id: ctx.site.id})
      assert [second, first] = findings(ctx)
      assert second.evidence_id == newest.id
      assert {first.lesson_id, second.lesson_id} == {id, id}
      assert %{count: 2} = Basis.evidence(lesson, ctx.admin, limit: 1, count: true)
    end

    test "leaves its evidence when the run is gone", ctx do
      %{run: run, note: lesson} = learned!(ctx)
      Ash.destroy!(run, action: :drop_with_workflow, tenant: ctx.site.id, authorize?: false)

      assert [%{run_id: nil, step_id: "write", check: "rule.length"}] =
               evidence(%{note_id: lesson.id, site_id: ctx.site.id})
    end

    test "read by two jobs at once leaves one proposal", ctx do
      {run, _workflow} = repaired_run!(ctx)
      for _job <- 1..2, do: says!(ctx.stand_in, @new)

      [:ok, :ok] =
        1..2
        |> Enum.map(fn _job -> Task.async(fn -> RunRepairs.teach(run) end) end)
        |> Task.await_many(:infinity)

      assert [_one] = read(LessonReview, ctx)
      assert [_lesson] = KnowledgeNote |> Ash.Query.filter(kind == :lesson) |> read(ctx)
    end

    test "says with no model what the check found, once two runs were repaired", ctx do
      {run, workflow} = repaired_run!(ctx)
      {second, _workflow} = repaired_run!(ctx, workflow: workflow)
      no_model!(ctx)
      reviews = taught!(run) ++ taught!(second)
      assert [:proposed] = for(%{note_id: "" <> _id} <- reviews, do: :proposed)
    end

    test "leaves the run as it was when the model fails or the month is spent", ctx do
      {run, workflow} = repaired_run!(ctx)
      AI.expect_call(ctx.stand_in, {:status, 400})
      assert [%{state: :skipped, note_id: nil}] = taught!(run)
      assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded

      {:ok, _put} =
        MishkaCmsCore.Settings.put("automation.learning.month_cap", 0, site_id: ctx.site.id)

      {run, _workflow} = repaired_run!(ctx, workflow: workflow)
      assert [%{state: :skipped, why: "" <> _why}] = taught!(run)
    end
  end

  describe "nothing is learned" do
    test "from a check that passed at once, or never", ctx do
      {at_once, _workflow} = repaired_run!(ctx, texts: ["Green tea"])
      assert taught!(at_once) == []
      {never, _workflow} = repaired_run!(ctx, texts: [@long, @long])
      assert never.state == :waiting
      assert taught!(never) == []
      assert read(LessonReview, ctx) == []
    end

    test "from a check a person let through", ctx do
      {run, _workflow} = repaired_run!(ctx, texts: [@long, @long])

      Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read_one!(opts(ctx))
      |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx))

      :ok = drain(except: [:knowledge_eval])
      assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
      assert taught!(run) == []
    end

    test "from a held-back example, or a run that starts as one", ctx do
      {run, workflow} = repaired_run!(ctx)
      suite = Evals.workflow_suite!(workflow, ctx.admin)

      Ash.Seed.seed!(EvalCase, %{
        site_id: ctx.site.id,
        suite_id: suite.id,
        name: "Held",
        input: %{"start" => run.input},
        held: true
      })

      assert MapSet.member?(Sealed.of_runs([run], ctx.site.id), run.id)
      assert taught!(run) == []
      assert read(EvalCandidate, ctx) == []
    end

    test "from a sandbox try, a try of an example and a run in memory: none of them queues the job",
         ctx do
      {run, _workflow} = repaired_run!(ctx)
      # No action makes a live run one of these once it is over.
      for given <- [%{sandbox: true}, %{trial_of_id: run.workflow_id}, %{mode: :memory}] do
        Ash.Seed.update!(run, given)
        assert taught!(run) == []
        Ash.Seed.update!(run, %{sandbox: false, trial_of_id: nil, mode: :durable})
      end

      jobs = Oban.Job |> repo().all() |> Enum.filter(&(&1.worker =~ "Workers.Teach"))
      assert [_the_live_ones] = jobs
    end

    test "and a run with no check queues nothing", ctx do
      draft = %{
        "meta" => %{"name" => "Say it"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "say", "name" => "Say"}],
        "steps" => [
          %{
            "id" => "say",
            "group" => "say",
            "type" => "flow.log",
            "name" => "Say",
            "settings" => %{"message" => "Done."}
          }
        ],
        "pipes" => []
      }

      {run, _workflow} = repaired_run!(ctx, draft: draft, texts: [])
      assert run.state == :succeeded
      refute Enum.any?(repo().all(Oban.Job), &(&1.worker =~ "Workers.Teach"))
    end
  end

  describe "its run as an example" do
    test "waits once with its check, whoever offered it first, and is not held back", ctx do
      {first, workflow} = repaired_run!(ctx)
      Evals.workflow_suite!(workflow, ctx.admin)
      says!(ctx.stand_in, @new)
      [_review] = taught!(first)

      assert [%{why: :check, check: "" <> _name, state: :waiting, lesson: true} = candidate] =
               read(EvalCandidate, ctx)

      assert candidate.run_id == first.id
      [finding] = findings(ctx)
      _said = Candidates.of_finding(finding, ctx.admin)
      assert [%{id: id}] = read(EvalCandidate, ctx)
      assert id == candidate.id

      {:ok, _kept} = Scope.update(candidate, :keep, %{mark: :good}, ctx.admin)

      assert [%{held: false}] =
               EvalCase |> Ash.Query.filter(from_run_id == ^first.id) |> read(ctx)
    end

    test "is none for a workflow without a suite", ctx do
      learned!(ctx)
      assert read(EvalCandidate, ctx) == []
    end
  end

  describe "a lesson written from a finding" do
    setup ctx do
      {_run, _workflow} = repaired_run!(ctx, texts: [@long, @long])
      for _round <- 1..2, do: asked(ctx)
      [finding] = findings(ctx)
      %{finding: finding}
    end

    test "waits, names its writer and asks no model", ctx do
      text = "Say it in two words."

      assert {:ok, %{evidence_id: "" <> _id}} =
               Scope.update(ctx.finding, :write_lesson, %{text: text}, ctx.admin)

      [finding] = findings(ctx)
      lesson = note(finding.lesson_id, ctx)

      assert %{state: :needs_approval, kind: :lesson, added_by_id: writer} = lesson
      assert writer == ctx.admin.id
      assert %{state: :open} = share_request(lesson)

      assert [%{kind: :finding, check: "rule.length", step_id: "write"}] =
               evidence(%{note_id: lesson.id, site_id: ctx.site.id})

      nobody_asked!(ctx)
      assert read(LessonReview, ctx) == []
      assert [%{text: ^text}] = Lessons.rows(ctx.admin, :proposed)
    end

    test "is for who may read the finding and write in Knowledge, of this site", ctx do
      text = %{text: "Say it in two words."}

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      for nobody <- [reader, stranger], do: refused!(ctx.finding, text, nobody)
      assert [%{lesson_id: nil}] = findings(ctx)

      master = master!()
      assert {:ok, %{site_id: site_id}} = Scope.update(ctx.finding, :write_lesson, text, master)
      assert site_id == ctx.site.id

      # Who reads what the checks found and no lessons sees the finding alone.
      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        opts(ctx)
      )

      assert [%{lesson: nil}] = findings(ctx, viewer)
      assert [%{lesson: %{title: "" <> _title}}] = findings(ctx)
    end
  end

  defp refused!(finding, params, actor),
    do:
      assert(
        {:error, %Ash.Error.Forbidden{}} = Scope.update(finding, :write_lesson, params, actor)
      )

  test "the lists of lessons are kept to a check and a kind of evidence", ctx do
    %{note: %{id: id}} = learned!(ctx)
    kept = fn kept -> ctx.admin |> Lessons.rows(:proposed, kept: kept) |> Enum.map(& &1.id) end
    assert kept.(%{check: "rule.length"}) == [id]
    assert kept.(%{check: "rule.holds"}) == []
    assert kept.(%{kind: :check}) == [id]
    assert kept.(%{kind: :answer}) == []
  end

  test "who may read Knowledge and not the run sees the evidence and none of the run's words",
       ctx do
    %{run: run, note: lesson} = learned!(ctx)

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:knowledge"],
        site_id: ctx.site.id
      )

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
      opts(ctx)
    )

    assert %{results: [seen]} = Basis.evidence(lesson, reader, limit: 5)
    assert {seen.run_id, seen.check} == {run.id, "rule.length"}
    refute inspect(seen) =~ "long text"

    assert {:error, _not_theirs} =
             MishkaAutomation.get_run(run.id, actor: reader, tenant: ctx.site.id)
  end

  test "the week counts what was repaired, proposed from it, read and retired, beside the week before",
       ctx do
    %{run: run, note: lesson, review: review} = learned!(ctx)

    assert %{
             repaired: 1,
             from_repairs: 1,
             readers: 0,
             retired: 0,
             before: %{repaired: 0, from_repairs: 0}
           } =
             Week.numbers(ctx.admin)

    week_ago = DateTime.add(DateTime.utc_now(), -8, :day)
    # No action moves what happened into last week.
    Ash.Seed.update!(review, %{inserted_at: week_ago})

    MishkaAutomation.StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> read(ctx)
    |> Enum.each(&Ash.Seed.update!(&1, %{inserted_at: week_ago}))

    for at <- [DateTime.utc_now(), DateTime.utc_now(), week_ago],
        do:
          Ash.Seed.seed!(MishkaAutomation.KnowledgeRead, %{
            site_id: ctx.site.id,
            run_id: run.id,
            step_id: "write",
            note_id: lesson.id,
            title: "Read",
            scope: :project,
            outcome: :read,
            inserted_at: at
          })

    Ash.Seed.update!(lesson, %{state: :old, old_at: week_ago})

    assert %{
             repaired: 0,
             from_repairs: 0,
             readers: 1,
             retired: 0,
             before: %{repaired: 1, from_repairs: 1, readers: 1, retired: 1}
           } = Week.numbers(ctx.admin)

    Ash.Seed.update!(run, %{sandbox: true})
    assert %{readers: 0, before: %{repaired: 0, readers: 0}} = Week.numbers(ctx.admin)
  end

  defp repo, do: Application.fetch_env!(:mishka_cms_core, :repo)

  test "a run that is over is never changed by what it taught", ctx do
    %{run: run} = learned!(ctx)
    after_it = Run |> Ash.get!(run.id, opts(ctx))

    assert Map.take(after_it, [:state, :finished_at, :steps_done]) ==
             Map.take(run, [:state, :finished_at, :steps_done])
  end
end
