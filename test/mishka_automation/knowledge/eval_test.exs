# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EvalTest do
  @moduledoc """
  Knowledge's eval suite (#242) end to end, by words and on the test embedder
  (`MishkaAutomation.Test.KnowledgeStubEmbedder`), with no provider called: a suite that passes,
  a new note that pushes an expected one to place five and the case got worse, a run as a reader
  who may not read a memory, a run after a number of notes, a hybrid run beside words alone, and a
  site admin of another site who sees none of it. Plugins' cases and the gate of a new space are in
  `MishkaAutomation.Knowledge.EvalPluginTest`, which plugs into node-wide events.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval
  import MishkaAutomation.Test.Evals, only: [verdict: 1]

  alias MishkaAutomation.{EvalCase, EvalRun, Evals, EvalSuite, Knowledge, KnowledgeSearch}
  alias MishkaAutomation.Knowledge.Eval

  doctest Eval, only: [recall: 2, reciprocal_rank: 1, numbers: 1]

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  defp notes!(ctx) do
    refunds =
      note!(ctx.memory,
        title: "Refund policy",
        text: "Refunds are paid back within fourteen days of the request.",
        actor: ctx.admin
      )

    parcels =
      note!(ctx.memory,
        title: "Parcels",
        text: "Parcels leave the warehouse every Monday and Thursday.",
        actor: ctx.admin
      )

    index!(ctx.site)
    %{refunds: refunds, parcels: parcels}
  end

  describe "a run by words" do
    test "a suite whose expected notes come first passes, with its numbers and a span", ctx do
      %{refunds: refunds, parcels: parcels} = notes!(ctx)
      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "refunds", question: "how many days do refunds take", expect: [refunds])
      case!(suite, "parcels", question: "when do parcels leave the warehouse", expect: [parcels])
      ref = watch_telemetry([Eval.span_event() ++ [:stop]])

      run = run!(suite)

      assert %EvalRun{state: :done, cases: 2, passing: 2, worse: 0, passed: true} = run
      assert %{"mode" => "words"} = run.about
      assert %{"recall_3" => 1.0, "mrr" => 1.0} = ranks(run)
      assert run.reader_id == ctx.admin.id
      assert %{"all" => %{cases: 2, passing: 2}} = atomize(ranks(run)["memories"])
      assert_case(run, "refunds", state: :pass, rank: 1, passed: true)

      assert_received {[:mishka_cms, :automation_knowledge, :eval, :stop], ^ref,
                       %{cases: 2, passing: 2, mrr: 1.0}, %{outcome: :passed, mode: :words}}

      assert [] = Ash.read!(KnowledgeSearch, tenant: ctx.site.id, authorize?: false)

      suite = Ash.get!(EvalSuite, suite.id, tenant: ctx.site.id, authorize?: false)
      assert %{asked_at: nil, changes_since: 0} = suite
      assert suite.settings_key == Eval.settings_key()
    end

    test "a new note that pushes the expected one to place five makes the case got worse", ctx do
      %{refunds: refunds} = notes!(ctx)
      suite = suite!(ctx.site, ctx.admin, runs_on: :hand)

      case!(suite, "refunds",
        question: "refund request",
        expect: [refunds],
        memory: ctx.memory
      )

      assert %{passing: 1} = run!(suite)

      for n <- 1..4 do
        note!(ctx.memory,
          title: "Refund request form #{n}",
          text:
            "A refund request, a refund request form and a refund request reply, number #{n}.",
          actor: ctx.admin
        )
      end

      index!(ctx.site)
      run = run!(suite)

      assert %{passing: 0, worse: 1, passed: false} = run
      result = assert_case(run, "refunds", state: :fail, change: :broke, passed: false, rank: 5)
      assert length(verdict(result).evidence["above"]) == 4
      assert %{"recall_10" => 1.0, "mrr" => 0.2} = ranks(run)

      assert %{worse: 1} = atomize(ranks(run)["memories"])[ctx.memory.id]
    end

    test "a held-back case still runs and counts", ctx do
      %{refunds: refunds} = notes!(ctx)
      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "held", question: "refunds", expect: [refunds], held: true)

      assert %{cases: 1, passing: 1} = run!(suite)
    end
  end

  describe "who it reads as" do
    test "a case is found only where its reader may find it", ctx do
      %{refunds: refunds} = notes!(ctx)
      other = memory!(ctx.site, kind: :project, project_id: ctx.project.id, actor: ctx.admin)

      hidden =
        note!(other, title: "Desk refunds", text: "Desk refunds by hand.", actor: ctx.admin)

      index!(ctx.site)

      reader = reader(ctx.site)
      suite = suite!(ctx.site, reader)
      case!(suite, "seen", question: "refunds", expect: [refunds])
      case!(suite, "hidden", question: "desk refunds by hand", expect: [hidden], memory: other)

      run = run!(suite)

      assert_case(run, "seen", state: :pass)
      assert_case(run, "hidden", state: :fail, change: nil, rank: nil, top: [])
    end

    test "a suite that reads as nobody, or as a person who may not read Knowledge, fails", ctx do
      {:ok, suite} = Eval.suite(ctx.site.id)
      assert %{state: :failed, failure: "It reads as nobody yet." <> _} = run!(suite)

      nobody = create_user_with_permissions!([], site_id: ctx.site.id)
      suite = suite!(ctx.site, nobody)
      assert %{state: :failed, failure: failure} = run!(suite)
      assert failure =~ "may not read Knowledge"
    end
  end

  describe "when it runs" do
    test "notes gained ask a run once they reach the suite's number", ctx do
      suite = suite!(ctx.site, ctx.admin, after_changes: 2)
      note!(ctx.memory, title: "One", text: "The first note.", actor: ctx.admin)
      index!(ctx.site)

      assert %{asked_at: nil, changes_since: 1} =
               Ash.get!(EvalSuite, suite.id, tenant: ctx.site.id, authorize?: false)

      note!(ctx.memory, title: "Two", text: "The second note.", actor: ctx.admin)
      index!(ctx.site)

      assert %{asked_at: %DateTime{}, asked_why: "changes", changes_since: 2} =
               Ash.get!(EvalSuite, suite.id, tenant: ctx.site.id, authorize?: false)

      drain!()
      assert %{why: "changes", state: :done} = last_run(suite)

      assert %{asked_at: nil, changes_since: 0} =
               Ash.get!(EvalSuite, suite.id, tenant: ctx.site.id, authorize?: false)
    end

    test "a suite that runs only by hand is not asked by notes or the night", ctx do
      suite = suite!(ctx.site, ctx.admin, after_changes: 1, runs_on: :hand)
      note!(ctx.memory, title: "One", text: "The first note.", actor: ctx.admin)
      index!(ctx.site)
      Evals.ask_all(:night)

      assert %{asked_at: nil} =
               Ash.get!(EvalSuite, suite.id, tenant: ctx.site.id, authorize?: false)
    end

    test "the night asks the suites of every site that run each night, the settings those read with others",
         ctx do
      suite = suite!(ctx.site, ctx.admin)
      other = create_site!()
      {:ok, elsewhere} = Eval.suite(other.id)
      by_hand = create_site!()
      suite!(by_hand, ctx.admin, runs_on: :hand)
      row = &Ash.get!(EvalSuite, &1.id, tenant: &1.site_id, authorize?: false)

      Evals.ask_all(:night)
      assert %{asked_why: "night"} = row.(suite)
      assert %{asked_why: "night"} = row.(elsewhere)

      suite |> row.() |> Evals.queue()
      drain!()
      assert %{asked_at: nil, settings_key: key} = row.(suite)
      assert key == Eval.settings_key()

      Evals.ask_all(:settings)
      assert %{asked_at: nil} = row.(suite)

      suite
      |> row.()
      |> Ash.Changeset.for_update(:begun, %{settings_key: "old"}, authorize?: false)
      |> Ash.update!()

      Evals.ask_all(:settings)
      assert %{asked_why: "settings"} = row.(suite)
      assert %{asked_why: "night"} = row.(elsewhere)
    end

    test "Run it now asks a run as the person, who becomes its reader", ctx do
      %{refunds: refunds} = notes!(ctx)
      {:ok, suite} = Eval.suite(ctx.site.id)
      case!(suite, "refunds", question: "refunds", expect: [refunds])

      MishkaAutomation.ask_eval_run!(suite, opts(ctx))
      drain!()

      assert %{why: "hand", by_id: by, reader_id: by, passing: 1} = last_run(suite)
      assert by == ctx.admin.id
    end

    test "a person who only reads Knowledge cannot run it or change it", ctx do
      {:ok, suite} = Eval.suite(ctx.site.id)
      reader = reader(ctx.site)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.ask_eval_run(suite, opts(ctx, reader))

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.configure_eval_suite(suite, %{bar: 50}, opts(ctx, reader))

      assert {:ok, %EvalSuite{}} =
               MishkaAutomation.eval_suite("knowledge.search", opts(ctx, reader))
    end
  end

  describe "with an embedder" do
    test "a hybrid run keeps the words arm's numbers beside its own", ctx do
      stub_embedder(ctx.site, [["refund", "money back", "reimburse"]])

      refunds =
        note!(ctx.memory,
          title: "Refunds",
          text: "A refund takes fourteen days.",
          actor: ctx.admin
        )

      note!(ctx.memory, title: "Parcels", text: "Parcels leave on Mondays.", actor: ctx.admin)
      index!(ctx.site)
      embed!(ctx.site)

      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "meaning", question: "how do I get my money back", expect: [refunds])

      run = run!(suite)

      assert %{about: %{"mode" => "hybrid"}, model: "concepts", passing: 1} = run
      assert %{"words" => %{"passing" => 0, "cases" => 1}} = ranks(run)
      assert_case(run, "meaning", rank: 1, words_rank: nil)
    end
  end

  describe "another site" do
    test "a site admin of another site sees none of the suite, its cases or runs", ctx do
      %{refunds: refunds} = notes!(ctx)
      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "refunds", question: "refunds", expect: [refunds])
      run!(suite)

      other = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      for resource <- [EvalSuite, EvalCase, EvalRun, MishkaAutomation.EvalResult] do
        assert [] = Ash.read!(resource, actor: admin, tenant: other.id)
        assert [] = Ash.read!(resource, actor: admin, tenant: ctx.site.id)
      end
    end
  end

  defp atomize(map),
    do:
      Map.new(map, fn {key, numbers} ->
        {key, Map.new(numbers, fn {k, v} -> {String.to_existing_atom(to_string(k)), v} end)}
      end)
end
