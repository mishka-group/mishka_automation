# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsFromRunsTest do
  @moduledoc """
  A workflow's runs and the answers on its cards become examples of its eval suite (#331), on the real
  engine with "A URL to a draft blog post, with approval" (`MishkaAutomation.Test.UrlToDraft`): a refused
  draft makes one lesson and one run that waits, with the reason typed once; "Not now", a trial and a
  personal note make none; a run that is kept is an example without private details that tries the same
  page again with nothing asked outside; and a kind of problem becomes a check of them all.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals,
    only: [examples: 1, try!: 2, workflow_suite!: 2, workflow_suite!: 3]

  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{EvalCandidate, EvalCase, KnowledgeNote, KnowledgeRead, Scope}
  alias MishkaAutomation.Evals.{Candidates, FromTemplate, OfRun, Proposals}
  alias MishkaAutomation.Evals.Source.Answers
  alias MishkaAutomation.Test.{BlogDesk, UrlToDraft}

  @url UrlToDraft.url()

  setup :set_req_test_to_shared

  setup do
    BlogDesk.install!()
    site = create_site!()

    admin =
      create_user_with_permissions!(
        [
          "admin:dashboard:automation:*",
          "admin:dashboard:automation:knowledge:write",
          "admin:dashboard:blog:post"
        ],
        site_id: site.id,
        name: "Mona Haddad"
      )

    ctx = %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    ctx = Map.merge(ctx, models!(site, admin, %{}))
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
    workflow = made!(ctx)

    Map.merge(ctx, %{
      workflow: workflow,
      suite: workflow_suite!(workflow, admin)
    })
  end

  defp ran!(ctx, title, answer) do
    page!("<html><body><h1>Mugs</h1><p>Ask desk@shop.co for the blue mug.</p></body></html>")
    facts!(ctx)
    writes!(ctx, "<p>Mona Haddad has them. Write to desk@shop.co.</p>", title)
    run = run!(ctx, ctx.workflow)
    answer!(ctx, run, answer)
  end

  defp refused(reason, kind \\ "wrong"),
    do: %{"answer" => "rejected", "reason_kind" => kind, "note" => reason, "lesson" => false}

  defp waiting(ctx) do
    EvalCandidate
    |> Ash.Query.for_read(:waiting, %{suite_id: ctx.suite.id},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.read!(page: false)
  end

  defp keep!(ctx, candidate, args),
    do: Scope.update(candidate, :keep, args, ctx.admin)

  test "the suite of a workflow made from a template starts with the template's examples", ctx do
    suite = workflow_suite!(made!(ctx), ctx.admin, template_examples: true)
    assert [_one, _two, _three, _four, _five] = brought = examples(suite)
    assert Enum.all?(brought, &(&1.source == FromTemplate.source()))
  end

  test "a second page that brings the same examples at the same moment adds none", ctx do
    workflow = made!(ctx)
    suite = workflow_suite!(workflow, ctx.admin, template_examples: true)
    before = examples(suite)

    assert FromTemplate.bring(suite, workflow) == length(before)
    assert examples(suite) == before
  end

  test "a refusal is typed once: one lesson waits and one run waits, with the same reason", ctx do
    run = ran!(ctx, "Mugs", %{refused("It invents a price.") | "lesson" => true})

    assert [candidate] = waiting(ctx)
    assert {candidate.why, candidate.run_id, candidate.lesson} == {:rejected, run.id, true}

    assert {:ok, read} = OfRun.read(candidate)
    assert read.said == "It invents a price."

    lesson =
      KnowledgeNote
      |> Ash.Query.filter(kind == :lesson)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    assert lesson.title =~ "It invents a price."

    card =
      Ash.get!(MishkaAutomation.Wait, candidate.card_id, tenant: ctx.site.id, authorize?: false)

    assert card.then_text =~ "on Evals as an example"
  end

  test "an answer that says nothing of the draft makes none", ctx do
    ran!(ctx, "Mugs", refused("We post it next week.", "not_now"))
    assert waiting(ctx) == []
  end

  test "asked twice, the runs of the workflow wait once, and one that read a personal note never",
       ctx do
    kept = ran!(ctx, "Mugs", refused("Not today.", "not_now"))
    personal = ran!(ctx, "Cups", refused("Not today.", "not_now"))
    read_personal!(ctx, personal)

    :ok = Candidates.offer(ctx.suite)
    :ok = Candidates.offer(ctx.suite)

    assert [%{why: :run, run_id: run_id}] = waiting(ctx)
    assert run_id == kept.id
  end

  defp read_personal!(ctx, run) do
    Ash.Seed.seed!(KnowledgeRead, %{
      site_id: ctx.site.id,
      run_id: run.id,
      scope: :personal,
      title: "Mine"
    })
  end

  test "a kept run is an example without private details that asks nothing outside", ctx do
    run = ran!(ctx, "Mugs", refused("Too short."))
    [candidate] = waiting(ctx)

    assert {:ok, %{state: :not_good, case_id: case_id}} =
             keep!(ctx, candidate, %{
               mark: :not_good,
               problem: "Too short",
               input: %{"url" => @url}
             })

    kase = Ash.get!(EvalCase, case_id, tenant: ctx.site.id, authorize?: false)
    assert {kase.origin, kase.from_run_id} == {:run, run.id}
    assert kase.input["start"] == %{"url" => @url}
    assert kase.kept["fetch"]["output"]["body"] =~ "Ask [email] for the blue mug."
    refute inspect(kase) =~ "desk@shop.co"
    refute inspect(kase) =~ "Mona"
    assert waiting(ctx) == []

    stub_net(fn _conn -> flunk("the page was asked again") end)
    for _try <- 1..3, do: facts!(ctx) && writes!(ctx)
    ran = try!(ctx.suite, ctx.admin)
    assert {ran.cases, ran.passing} == {1, 1}

    assert {:error, _read} = keep!(ctx, candidate, %{mark: :good})
  end

  test "a run a master started and answered is without the master's name too", ctx do
    master =
      ["*"]
      |> create_user_with_permissions!()
      |> Ash.Seed.update!(%{name: "Omar Nasser"})
      |> MishkaCmsCore.Accounts.AdminSite.acting(ctx.site.id)

    ran!(%{ctx | admin: master}, "The mugs of Omar Nasser", refused("Omar knows it."))
    [candidate] = waiting(ctx)

    assert {:ok, read} = OfRun.read(candidate)
    assert read.said == "[name] knows it."
    refute inspect({read.input, read.data}) =~ "Omar"
  end

  test "a not good run needs what was wrong, and who may not change the suite reads none", ctx do
    ran!(ctx, "Mugs", refused("Too short."))
    [candidate] = waiting(ctx)
    assert {:error, _said} = keep!(ctx, candidate, %{mark: :not_good})

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    other =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    for actor <- [viewer, other] do
      assert [] == Ash.read!(EvalCandidate, actor: actor, tenant: ctx.site.id, page: false)
      assert {:error, _refused} = Scope.update(candidate, :put_aside, %{why: :skipped}, actor)
      assert {:error, _refused} = Scope.update(candidate, :keep, %{mark: :good}, actor)
    end
  end

  test "a kind of problem becomes a check of every example made from the runs", ctx do
    long = "Mugs in blue, green and red are back in our shop since Monday"

    for {title, mark, problem} <- [
          {"Mugs are back", :good, nil},
          {long, :not_good, "The title is too long"}
        ] do
      ran!(ctx, title, refused("Not today.", "not_now"))
      :ok = Candidates.offer(ctx.suite)
      [candidate] = waiting(ctx)
      assert {:ok, _kept} = keep!(ctx, candidate, %{mark: mark, problem: problem})
    end

    assert [%{problem: "The title is too long", runs: 1, checks: [check | _others]}] =
             Proposals.of(ctx.suite)

    assert check["options"] == %{
             "path" => "steps.write.output.title",
             "unit" => "letters",
             "most" => 13
           }

    assert {:ok, _suite} =
             Scope.update(
               ctx.suite,
               :take_check,
               %{problem: "The title is too long", check: check},
               ctx.admin
             )

    assert Proposals.of(ctx.suite) == []
    assert Enum.all?(examples(ctx.suite), &(check in &1.expect))
  end

  test "one approval in five is picked at random, five a week for a workflow", ctx do
    picked = for _id <- 1..1000, Answers.in_pick?(Ash.UUID.generate()), do: 1
    assert length(picked) in 150..250

    ran!(ctx, "Mugs", refused("Not today.", "not_now"))
    :ok = Candidates.offer(ctx.suite)
    [candidate] = waiting(ctx)
    assert Answers.room?(ctx.suite, %{why: :picked})

    for _n <- 1..5 do
      run = start_run!(%{workflow_id: ctx.workflow.id, input: %{"url" => @url}}, opts(ctx))

      Ash.Seed.seed!(EvalCandidate, %{
        site_id: ctx.site.id,
        suite_id: ctx.suite.id,
        run_id: run.id,
        source: candidate.source,
        why: :picked
      })
    end

    refute Answers.room?(ctx.suite, %{why: :picked})
    assert Answers.room?(ctx.suite, %{why: :rejected})
  end
end
