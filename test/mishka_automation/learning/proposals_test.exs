# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.ProposalsTest do
  @moduledoc """
  The lessons a site is proposed each night (#338), over real runs whose model's draft a person
  judged: which answers make one, its words with a model and without, what a dismissal changes, whose
  night it is, and where an approved lesson is read.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge,
    only: [decide_share: 4, share_request: 1]

  import MishkaAutomation.Test.Lessons, only: [evidence: 1]

  require Ash.Query

  alias MishkaAutomation.AI.Evals.Workflow, as: Subject
  alias MishkaAutomation.{EvalCase, Knowledge, KnowledgeNote, KnowledgeNoteVersion}
  alias MishkaAutomation.{KnowledgeShareRequest, ModelJob, Scope, Wait}
  alias MishkaAutomation.Learning.{Judged, Proposals}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.Draft

  @wrong "It quotes a price the page never gives."

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx) ++ [fallback: false, models: ["stand-in-small"]])
    ctx = Map.put(ctx, :stand_in, stand_in)
    Map.put(ctx, :workflow, workflow!(ctx))
  end

  # A model writes, another names it, and a person judges the name.
  defp workflow!(ctx, project \\ nil) do
    step = fn id, type, settings ->
      %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}
    end

    draft = %{
      "meta" => %{"name" => "Drafts #{System.unique_integer([:positive])}"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(id <- ~w(plan write ask), do: %{"key" => id, "name" => id}),
      "pipes" => [%{"from" => "plan", "to" => "write"}, %{"from" => "write", "to" => "ask"}],
      "steps" => [
        step.("plan", "ai.generate", %{"prompt" => "Plan it."}),
        step.("write", "ai.generate", %{"prompt" => "Write it."}),
        step.("ask", "approval", %{
          "prompt" => "Post it?",
          "answered_by" => ["user:" <> ctx.admin.id]
        })
      ]
    }

    published_workflow!(%{project_id: (project || ctx.project).id, draft: draft}, opts(ctx))
  end

  defp run!(ctx, workflow) do
    for text <- ["A plan", "A draft"], do: AI.expect_call(ctx.stand_in, {:text, text})
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp judged!(ctx, answer, workflow \\ nil) do
    run = run!(ctx, workflow || ctx.workflow)

    card =
      Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    {:ok, answered} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)
    drain()
    answered
  end

  defp refused(reason, kind \\ "wrong", lesson \\ false),
    do: %{"answer" => "rejected", "note" => reason, "reason_kind" => kind, "lesson" => lesson}

  # The wire the test kit speaks answers the lesson as the JSON of its shape.
  defp says!(ctx, lesson),
    do: AI.expect_call(ctx.stand_in, {:object, %{"lesson" => lesson}})

  defp no_model!(ctx) do
    ModelJob
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.each(&Ash.destroy!(&1, action: :clear, tenant: ctx.site.id, authorize?: false))
  end

  defp propose(ctx, days \\ 0),
    do: Proposals.site(ctx.site.id, DateTime.add(DateTime.utc_now(), days, :day))

  defp text(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Map.fetch!(:text)
  end

  defp lesson(id, ctx),
    do: Ash.get!(KnowledgeNote, id, action: :engine_read, tenant: ctx.site.id, authorize?: false)

  describe "what makes a proposal" do
    test "two answers of one step that say it was wrong, and none twice", ctx do
      first = judged!(ctx, refused(@wrong))
      assert propose(ctx) == []

      judged!(ctx, refused("We post it next week.", "not_now"))
      judged!(ctx, refused("Too long", "wrong"))
      judged!(ctx, %{"answer" => "approved"})
      judged!(ctx, refused("Another workflow's own trouble."), workflow!(ctx))
      assert propose(ctx) == []

      last = judged!(ctx, refused("The title promises a discount.", "should_not"))
      no_model!(ctx)
      assert [note] = propose(ctx)

      assert %{
               kind: :lesson,
               state: :needs_approval,
               scope: :workflow,
               added_by_id: nil,
               added_through: :workflow,
               about_step_id: "write",
               about_ask_id: "ask",
               active_since: nil
             } = note

      assert note.about_workflow_id == ctx.workflow.id
      assert note.added_in_run_id == last.run_id
      assert Enum.sort(note.from_card_ids) == Enum.sort([first.id, last.id])

      assert note.source =~ "From" and note.source =~ "2" and
               note.source =~ "answers people refused"

      assert %{origin: :lesson, to_scope: :project, why: why} = share_request(note)
      assert why == note.source

      assert propose(ctx) == []
    end

    test "the step judged is the last model's before the card, never one after it or another run's",
         ctx do
      card = judged!(ctx, refused(@wrong))
      assert Judged.steps([card]) == %{card.id => "write"}

      assert Judged.steps([%{card | inserted_at: DateTime.add(card.inserted_at, -1, :day)}]) ==
               %{}

      assert Judged.steps([]) == %{}
    end

    test "older than 30 days counts for nothing", ctx do
      for _run <- 1..2, do: judged!(ctx, refused(@wrong))
      assert propose(ctx, 31) == []
      no_model!(ctx)
      assert [_note] = propose(ctx, 29)
    end

    test "the run of a held-back example teaches nothing", ctx do
      [one, _two, _three] = for _run <- 1..3, do: judged!(ctx, refused(@wrong))
      suite = MishkaAutomation.Test.Evals.workflow_suite!(ctx.workflow, ctx.admin)

      Ash.Seed.seed!(EvalCase, %{
        site_id: ctx.site.id,
        suite_id: suite.id,
        name: "Held",
        input: %{},
        held: true,
        from_run_id: one.run_id
      })

      no_model!(ctx)
      assert [note] = propose(ctx)
      assert length(note.from_card_ids) == 2
      refute one.id in note.from_card_ids
    end

    test "a reason kept by hand that still waits joins it", ctx do
      judged!(ctx, refused(@wrong, "wrong", true))
      judged!(ctx, refused("The price is not on the page."))
      no_model!(ctx)

      [mine] =
        KnowledgeNote
        |> Ash.Query.filter(kind == :lesson)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert {mine.about_step_id, mine.about_ask_id} == {"write", "ask"}
      asked = share_request(mine)
      assert [note] = propose(ctx)
      assert lesson(mine.id, ctx).state == :archived
      assert share_request(mine) == nil
      assert Ash.reload!(asked, tenant: ctx.site.id, authorize?: false).state == :taken_back
      assert length(note.from_card_ids) == 2
    end
  end

  describe "its words" do
    setup ctx do
      judged!(ctx, refused(@wrong))
      judged!(ctx, refused("The page has no price, yet the draft does."))
      :ok = asked_so_far(ctx)
    end

    defp asked_so_far(ctx) do
      for _call <- 1..4, do: AI.assert_asked(ctx.stand_in)
      :ok
    end

    test "are the model's sentence, made of the reasons and of nothing else", ctx do
      says!(ctx, "  Quote only what the page says.\n")
      assert [note] = propose(ctx)

      assert {text(note), note.title} ==
               {"Quote only what the page says.", "Quote only what the page says."}

      # What it rests on and the question itself are kept with it.
      assert [%{kind: :answer, outside: false}, %{kind: :answer}] =
               evidence(%{note_id: note.id, site_id: ctx.site.id})

      assert note.writer_model == "stand-in-small"

      assert [%{kind: :answer, state: :done, came: :new, model: "stand-in-small"} = review] =
               Ash.read!(MishkaAutomation.LessonReview, tenant: ctx.site.id, authorize?: false)

      assert {review.note_id, review.workflow_id} == {note.id, ctx.workflow.id}

      asked = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
      assert asked =~ @wrong
      assert asked =~ "The page has no price"
      refute asked =~ "A draft"
      refute asked =~ ctx.admin.id
    end

    test "are the newest reason with no model, with no answer and with one too long", ctx do
      port = ctx.stand_in.port
      AI.expect_call(ctx.stand_in, {:status, 400})
      assert [note] = propose(ctx)
      assert text(note) == "The page has no price, yet the draft does."

      dismiss!(note, ctx)
      for _run <- 1..3, do: judged!(ctx, refused("It names no source at all."))
      says!(ctx, String.duplicate("Long. ", 80))
      assert [note] = propose(ctx)
      assert text(note) == "It names no source at all."
      assert_receive {:ai_stand_in, ^port, _request}
    end

    test "are the newest reason, and no model is asked, once the month of the writer is used",
         ctx do
      {:ok, _} =
        MishkaCmsCore.Settings.put("automation.learning.month_cap", 0, site_id: ctx.site.id)

      assert [note] = propose(ctx)
      assert text(note) == "The page has no price, yet the draft does."
      assert note.writer_model == nil
      port = ctx.stand_in.port
      refute_received {:ai_stand_in, ^port, _request}
    end

    test "are the newest reason, and no model is asked, when a reason looks private", ctx do
      judged!(ctx, refused("Leave out desk@shop.co, it is her own."))
      for _call <- 1..2, do: AI.assert_asked(ctx.stand_in)
      assert [note] = propose(ctx)
      assert text(note) == "Leave out desk@shop.co, it is her own."
      port = ctx.stand_in.port
      refute_received {:ai_stand_in, ^port, _request}
    end
  end

  defp dismiss!(note, ctx),
    do:
      assert(
        {:ok, %{state: :kept_narrow}} =
          decide_share(share_request(note), "rejected", ctx.admin,
            note: "It is in the house style."
          )
      )

  test "dismissed, it takes three new answers for 30 days, and two after them", ctx do
    for _run <- 1..2, do: judged!(ctx, refused(@wrong))
    assert [note] = unanswered(ctx, 0)
    dismiss!(note, ctx)
    assert propose(ctx) == []

    for _run <- 1..2, do: judged!(ctx, refused("It still names a price."))
    assert propose(ctx) == []
    judged!(ctx, refused("It still names a price."))
    assert [again] = unanswered(ctx, 0)
    assert length(again.from_card_ids) == 3
  end

  test "a month after a dismissal two new answers are enough again", ctx do
    for _run <- 1..2, do: judged!(ctx, refused(@wrong))
    assert [note] = unanswered(ctx, 0)
    dismiss!(note, ctx)
    for _run <- 1..2, do: judged!(ctx, refused("It still names a price."))
    decided_days_ago!(note, 31)
    assert [_again] = unanswered(ctx, 0)
  end

  # Asks with the provider refusing, so the newest reason is the proposal.
  defp unanswered(ctx, days) do
    AI.expect_call(ctx.stand_in, {:status, 400})
    propose(ctx, days)
  end

  defp decided_days_ago!(note, days) do
    KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Ash.Seed.update!(%{decided_at: DateTime.add(DateTime.utc_now(), -days, :day)})
  end

  test "a night is the site's own: its schedule proposes at three there", ctx do
    for _run <- 1..2, do: judged!(ctx, refused(@wrong))
    AI.expect_call(ctx.stand_in, {:status, 400})
    zone = MishkaAutomation.Evals.Night.zone(ctx.site.id)
    today = Date.add(Date.utc_today(), 1)
    at = fn time -> today |> DateTime.new!(time, zone) |> DateTime.shift_zone!("Etc/UTC") end

    assert :ok = Proposals.nights(at.(~T[02:07:00]))
    assert lessons(ctx) == []
    assert :ok = Proposals.nights(at.(~T[03:07:00]))
    assert [_note] = lessons(ctx)
  end

  defp lessons(ctx) do
    KnowledgeNote
    |> Ash.Query.filter(kind == :lesson)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  describe "where it is read, once approved" do
    setup ctx do
      for _run <- 1..2, do: judged!(ctx, refused(@wrong))
      says!(ctx, "Quote only what the page says.")
      [note] = propose(ctx)
      for _call <- 1..5, do: AI.assert_asked(ctx.stand_in)
      %{note: note}
    end

    defp read_by(ctx, workflow) do
      run!(ctx, workflow)
      for _call <- 1..2, do: JSON.encode!(AI.assert_asked(ctx.stand_in).body["messages"])
    end

    defp fingerprints(workflow) do
      {:ok, definition} = Draft.definition(workflow.draft, workflow.site_id, [])
      {:ok, marks} = Subject.fingerprints(definition, workflow)
      marks
    end

    test "by its step alone, by its workflow, by the project and by the whole site", ctx do
      same = workflow!(ctx)
      other = workflow!(ctx, create_project!(%{name: "Shop"}, opts(ctx)))
      mine = ctx.workflow
      before = fingerprints(mine)

      for {to, read} <- [
            {"step", [{mine, [false, true]}, {same, [false, false]}]},
            {"workflow", [{mine, [true, true]}, {same, [false, false]}]},
            {"project", [{same, [true, true]}, {other, [false, false]}]},
            {"site", [{other, [true, true]}]}
          ] do
        assert {:ok, %{state: :approved} = approved} =
                 decide_share(share_request(ctx.note), "approved", ctx.admin, to: to)

        for {workflow, expected} <- read do
          assert expected == Enum.map(read_by(ctx, workflow), &(&1 =~ "Quote only what the page"))
        end

        now = fingerprints(mine)
        assert now["write"] != before["write"]
        assert now["plan"] != before["plan"] == (to != "step")
        assert %DateTime{} = lesson(ctx.note.id, ctx).active_since

        {:ok, %{state: :open}} = Scope.update(approved, :undo, %{}, ctx.admin)
        assert lesson(ctx.note.id, ctx).active_since == nil
      end

      assert fingerprints(mine) == before
    end

    test "a step whose settings turn lessons off reads none", ctx do
      {:ok, _approved} =
        decide_share(share_request(ctx.note), "approved", ctx.admin, to: "project")

      draft =
        update_in(ctx.workflow.draft, ["steps"], fn steps ->
          Enum.map(steps, fn
            %{"id" => "write"} = step ->
              put_in(step, ["settings", "notes"], %{"lessons" => false})

            step ->
              step
          end)
        end)

      deaf = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      assert [plan, write] = read_by(ctx, deaf)
      assert plan =~ "Quote only"
      refute write =~ "Quote only"
    end

    test "retired it is read no more; brought back it is measured from then", ctx do
      {:ok, _approved} =
        decide_share(share_request(ctx.note), "approved", ctx.admin, to: "workflow")

      active = lesson(ctx.note.id, ctx)

      {:ok, old} = Scope.update(active, :make_old, %{why: "It made them longer."}, ctx.admin)
      assert [false, false] == Enum.map(read_by(ctx, ctx.workflow), &(&1 =~ "Quote only"))

      {:ok, back} = Scope.update(old, :make_fresh, %{}, ctx.admin)
      assert DateTime.after?(back.active_since, active.active_since)
      assert [true, true] == Enum.map(read_by(ctx, ctx.workflow), &(&1 =~ "Quote only"))
    end
  end
end
