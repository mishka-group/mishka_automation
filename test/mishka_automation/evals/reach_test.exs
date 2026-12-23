# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.ReachTest do
  @moduledoc """
  Who reads and changes an eval suite (#328, `MishkaAutomation.Resources.Checks.EvalReach`): the
  permission of Evals reads how every suite did, the examples and what they got belong to the part
  they test, and neither one alone gives the other.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval

  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, EvalSuite, Knowledge}
  alias MishkaAutomation.Knowledge.Eval.FoundWithin

  @evals "admin:dashboard:automation:evals"
  @write "admin:dashboard:automation:evals:write"
  @knowledge "admin:dashboard:automation:knowledge"
  @memory "admin:dashboard:automation:knowledge:memory"

  setup :automation_site

  setup ctx do
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    note = note!(memory, title: "Refund policy", text: "Refunds take 14 days.", actor: ctx.admin)
    index!(ctx.site)
    suite = suite!(ctx.site, ctx.admin)
    kase = case!(suite, "refunds", question: "refunds", expect: [note])
    run = run!(suite)
    %{memory: memory, note: note, suite: suite, case: kase, run: run}
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp seen(ctx, actor) do
    for {name, resource} <- [suite: EvalSuite, run: EvalRun, case: EvalCase, result: EvalResult],
        {:ok, [_one]} <- [Ash.read(resource, opts(ctx, actor))],
        do: name
  end

  test "Evals reads the suite and its counts, Knowledge its questions too, nothing else reads any",
       ctx do
    assert seen(ctx, person(ctx, [@evals])) == [:suite, :run]
    assert seen(ctx, person(ctx, [@write])) == [:suite, :run]
    assert seen(ctx, person(ctx, [@knowledge])) == [:suite, :run, :case, :result]
    assert seen(ctx, person(ctx, [@evals, @knowledge])) == [:suite, :run, :case, :result]
    assert seen(ctx, person(ctx, ["admin:dashboard:automation:workflow"])) == []
  end

  test "changing it takes the part's manager, or Evals' write with the part's own reading", ctx do
    fields = %{
      suite_id: ctx.suite.id,
      input: %{"question" => "refunds"},
      expect: [FoundWithin.expect([%{note_id: ctx.note.id}], 3)]
    }

    for {permissions, allowed?} <- [
          {[@memory], true},
          {[@write, @knowledge], true},
          {[@write], false},
          {[@evals, @knowledge], false},
          {[@knowledge], false}
        ] do
      opts = opts(ctx, person(ctx, permissions))
      named = Map.put(fields, :name, Enum.join(permissions, " "))

      answers = [
        MishkaAutomation.configure_eval_suite(ctx.suite, %{bar: 80}, opts),
        MishkaAutomation.ask_eval_run(ctx.suite, opts),
        MishkaAutomation.add_eval_case(named, opts),
        MishkaAutomation.hold_eval_case(ctx.case, %{held: true}, opts)
      ]

      assert {permissions, Enum.map(answers, &elem(&1, 0))} ==
               {permissions, List.duplicate(if(allowed?, do: :ok, else: :error), 4)}
    end
  end

  test "stopping a run takes the same, and another site's person never can", ctx do
    running =
      Ash.Seed.seed!(EvalRun, %{
        site_id: ctx.site.id,
        suite_id: ctx.suite.id,
        why: "hand",
        state: :running,
        cases: 3,
        done: 1
      })

    other = create_site!()

    for {actor, tenant} <- [
          {person(ctx, [@evals, @knowledge]), ctx.site.id},
          {create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id),
           ctx.site.id}
        ] do
      assert {:error, _refused} =
               MishkaAutomation.stop_eval_run(running, actor: actor, tenant: tenant)
    end

    assert {:ok, %{state: :stopped, gates: gates}} =
             MishkaAutomation.stop_eval_run(running, opts(ctx, person(ctx, [@memory])))

    assert gates == %{}
  end

  test "a question of a memory that is gone gives no result, one not readable finds nothing",
       ctx do
    other = memory!(ctx.site, kind: :project, project_id: ctx.project.id, actor: ctx.admin)
    note!(other, title: "Desk refunds", text: "Refunds by hand.", actor: ctx.admin)
    index!(ctx.site)

    case!(ctx.suite, "desk",
      question: "refunds by hand",
      expect: [%{title: "Desk refunds"}],
      memory: other
    )

    assert %{passing: 2} = run!(ctx.suite)

    MishkaAutomation.Repo.delete!(other)
    run = run!(ctx.suite)

    assert %{cases: 2, passing: 1, no_result: 1, worse: 0, passed: false} = run

    assert_case(run, "desk",
      state: :no_result,
      change: :no_result,
      reason: "The memory it asks is not here any more."
    )
  end
end
