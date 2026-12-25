# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsJudgeTest do
  @moduledoc """
  A judge grades a rule in a person's words (#333), on "A URL to a draft blog post, with approval": the
  owner's rule "It says nothing the page does not say" is read by another model than the writer, with its
  sentence and its quote. Its word counts for nothing until it said of the marked answers what the
  site's own people said, and it is asked nothing when plain code already failed the answer. The
  models are stand-ins.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, except: [run!: 2, tried!: 1]
  import MishkaAutomation.Test.Judge, only: [record!: 4]
  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalCandidate, Evals, EvalSuite, Scope, Usage}
  alias MishkaAutomation.Evals.{Candidates, Judged, JudgeRules, Record}
  alias MishkaAutomation.Test.{AI, BlogDesk, UrlToDraft}
  alias MishkaAutomationWeb.Evals.Words

  @rule "It says nothing the page does not say"
  @title "steps.write.output.title"

  setup :set_req_test_to_shared

  setup do
    BlogDesk.install!()
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    ctx = %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}

    ctx =
      Map.merge(
        ctx,
        models!(site, admin, %{"stand-in-small" => {"1", "5"}, "stand-in-large" => {"1", "5"}})
      )

    judge = AI.stand_in!()

    AI.provider!(judge,
      actor: admin,
      tenant: site.id,
      models: ["judge-model"],
      prices: %{"judge-model" => {"1", "5"}},
      job: "judge",
      fallback: false
    )

    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
    workflow = made!(ctx)

    Map.merge(ctx, %{
      judge: judge,
      suite: workflow_suite!(workflow, admin, tries: 1),
      workflow: workflow
    })
  end

  defp judged, do: {"judge.written", %{rule: @rule}}

  defp example(ctx, name, expect),
    do:
      example!(ctx.suite, name, input: %{"start" => %{"url" => UrlToDraft.url()}}, expect: expect)

  defp tried!(ctx) do
    page!()
    facts!(ctx)
    writes!(ctx, "<p>It ships on Friday.</p>")
    try!(ctx.suite, ctx.admin)
  end

  defp says!(ctx, verdict, why, words \\ ""),
    do:
      AI.expect_call(
        ctx.judge,
        {:text, JSON.encode!(%{verdict: verdict, why: why, words: words}),
         usage: %{in: 200, out: 20}}
      )

  defp of_judge(result), do: Enum.find(result.verdicts, &(&1["check"] == "judge.written"))

  test "an unproven judge says what it found, and neither passes nor fails the example", ctx do
    example(ctx, "The mugs", [judged()])
    said = Evals.at_most(ctx.suite)
    says!(ctx, "no", "\"It ships on Friday\" is not on the page.", "It ships on Friday")

    run = tried!(ctx)
    result = assert_example(run, "The mugs", state: :no_result)

    assert %{
             "status" => "fail",
             "counts" => false,
             "source" => "judge",
             "reason" => "\"It ships on Friday\" is not on the page.",
             "evidence" => %{"words" => "It ships on Friday", "rule" => @rule}
           } = of_judge(result)

    # The judge was sent the page and the answer, never the writer's prompt or name.
    %{body: body} = AI.assert_asked(ctx.judge)
    sent = JSON.encode!(body)
    assert sent =~ "in stock again from Monday" and sent =~ @rule
    for hidden <- ["stand-in", "last_draft", "voice"], do: refute(sent =~ hidden, hidden)

    # What it cost is on the line of Evals, within what was said before.
    usage = Ash.read!(Usage, opts(ctx))
    assert [%{kind: :eval}] = Enum.filter(usage, &(&1.model == "judge-model"))
    assert Decimal.lt?(run.cost, said)
  end

  test "a rule of plain code that holds passes it, with the judge's warning beside it", ctx do
    example(ctx, "The mugs", [{"rule.value", %{path: @title, op: "not_empty"}}, judged()])
    says!(ctx, "no", "Friday is not on the page.")
    run = tried!(ctx)

    assert %{"status" => "fail", "counts" => false} =
             run |> assert_example("The mugs", state: :pass) |> of_judge()
  end

  test "an answer plain code failed already is not sent to the judge", ctx do
    example(ctx, "The mugs", [
      {"rule.holds", %{path: @title, texts: ["teapot"]}, must: true},
      judged()
    ])

    result = ctx |> tried!() |> assert_example("The mugs", state: :fail)

    assert %{"status" => "skipped", "reason" => "Not asked: a rule failed already."} =
             of_judge(result)
  end

  test "an optional rule that does not hold neither fails it nor keeps the judge from reading",
       ctx do
    record!(ctx.site.id, @rule, {16, 16}, {24, 25})
    example(ctx, "The mugs", [{"rule.holds", %{path: @title, texts: ["teapot"]}}, judged()])

    says!(ctx, "yes", "It is all on the page.")
    ctx |> tried!() |> assert_example("The mugs", state: :pass)

    says!(ctx, "no", "Friday is not on the page.")
    ctx |> tried!() |> assert_example("The mugs", state: :fail)
  end

  test "a proven judge fails it, and once the rule's words change it is untested again", ctx do
    record!(ctx.site.id, @rule, {16, 16}, {24, 25})
    kase = example(ctx, "The mugs", [judged()])
    says!(ctx, "no", "Friday is not on the page.")
    run = tried!(ctx)
    assert %{"counts" => true} = run |> assert_example("The mugs", state: :fail) |> of_judge()

    bench = Judged.bench(ctx.suite)
    assert Judged.proven?(bench, @rule)
    refute Judged.proven?(bench, @rule <> ", in any words")

    {:ok, _raised} = JudgeRules.put(ctx.admin, ctx.site.id, %{mark: 0.8, stops_from: 90})
    refute ctx.suite |> Judged.bench() |> Judged.proven?(@rule)
    assert kase.suite_id == ctx.suite.id
  end

  test "a judge that cannot tell, one that is away and a site without one are no result", ctx do
    record!(ctx.site.id, @rule, {16, 16}, {16, 16})
    example(ctx, "The mugs", [judged()])
    says!(ctx, "cannot_tell", "The page does not load.")
    result = ctx |> tried!() |> assert_example("The mugs", state: :no_result)
    assert of_judge(result)["reason"] =~ "The judge cannot tell."

    AI.expect_call(ctx.judge, {:status, 400})
    assert_example(tried!(ctx), "The mugs", state: :no_result)

    job = MishkaAutomation.ModelJob |> Ash.read!(opts(ctx)) |> Enum.find(&(&1.job == "judge"))
    :ok = Ash.destroy!(job, opts(ctx))
    result = ctx |> tried!() |> assert_example("The mugs", state: :no_result)
    assert of_judge(result)["reason"] =~ "The site has no judge that answers."
  end

  test "a judge whose price nobody knows says so before a run starts", ctx do
    example(ctx, "The mugs", [judged()])
    assert %Decimal{} = Evals.at_most(ctx.suite)

    AI.provider!(ctx.judge,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["judge-unpriced"],
      prices: %{},
      job: "judge",
      fallback: false
    )

    assert Evals.at_most(ctx.suite) == :unpriced
  end

  test "the answers people marked are the judge's own examples, and the record is what came out",
       ctx do
    for {text, mark, problem} <- [
          {"<p>The blue mug is back on Monday.</p>", :good, nil},
          {"<p>It ships on Friday.</p>", :not_good, "It invents things"},
          {"<p>Mug.</p>", :not_good, "It is too short"}
        ] do
      page!()
      facts!(ctx)
      writes!(ctx, text)
      run = run!(ctx, ctx.workflow)

      answer!(ctx, run, %{
        "answer" => "rejected",
        "reason_kind" => "not_now",
        "note" => "Later.",
        "lesson" => false
      })

      :ok = Candidates.offer(ctx.suite)

      candidate =
        EvalCandidate
        |> Ash.Query.for_read(:waiting, %{suite_id: ctx.suite.id}, opts(ctx))
        |> Ash.read_one!()

      assert {:ok, _kept} =
               Scope.update(candidate, :keep, %{mark: mark, problem: problem}, ctx.admin)
    end

    {:ok, marks} = Evals.suite(Record.subject(), ctx.site.id)
    check = Judged.rule(@rule, "It invents things")

    assert {:ok, _suite} =
             Scope.update(
               ctx.suite,
               :take_check,
               %{problem: "It invents things", check: check},
               ctx.admin
             )

    assert %{asked_why: "changes"} = Ash.get!(EvalSuite, marks.id, opts(ctx))

    # The judge accepts both: right of the good one, wrong of the invented one; the short one is not asked.
    for _asked <- 1..2, do: says!(ctx, "yes", "It is all there.")
    run = run!(marks)
    assert {run.cases, run.passing} == {2, 1}

    # Each is named by its run and the rule, and says whose it is.
    for kase <- examples(marks) do
      assert unmarked(kase.name) =~ ~r/^#[\d,]+ · #{@rule}$/u
      assert Words.origin(kase) == "Answers your people marked"
    end

    assert %{counts: %{good: 1, accepted: 1, bad: 1, caught: 0}, proven?: false, missing: missing} =
             ctx.suite |> Judged.bench() |> Judged.standing(@rule)

    assert unmarked(missing) =~ "With 1 miss it needs 25 bad ones; you have 1."

    # Asked again, nothing changed: the judge is not asked, and keeps its record.
    again = run!(marks)
    assert {again.cases, again.reused, again.passing} == {2, 2, 1}
  end
end
