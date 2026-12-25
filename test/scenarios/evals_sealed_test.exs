# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsSealedTest do
  @moduledoc """
  Two of the five examples of a workflow that writes a title are held back (#339). A changed prompt breaks one
  of them and one of the others: the other is named with what is wrong with it, the held-back one is only
  counted, so nobody writes the next prompt for it. After ten such decisions the suite asks for new ones.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Titles}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Evals.{Publish, Sealed}
  alias MishkaAutomation.EvalSuite

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    ctx = ready!(ctx)
    {workflow, suite} = titles!(ctx, "Titles", 0)

    for {name, n, held} <- [
          {"Post 1", 1, false},
          {"Post 2", 2, false},
          {"Post 3", 3, false},
          {"Sealed 4", 4, true},
          {"Sealed 5", 5, true}
        ] do
      example!(suite, name,
        input: %{"start" => %{"about" => "mug #{n}"}},
        held: held,
        expect: [
          {"rule.length", %{path: "steps.write.output.text", unit: "letters", most: 20},
           must: true}
        ]
      )
    end

    Map.merge(ctx, %{workflow: workflow, suite: suite})
  end

  test "a held-back example that breaks stops the publish and is counted, never named", ctx do
    look = try_draft!(ctx, "Write freely about {{input.about}}", [2, 5])
    assert %{state: :tried, said: :stop, run: run, why: why} = look
    assert run.worse == 2

    told = Enum.join(why, " ") <> JSON.encode!(run.report["publish"])
    assert told =~ "Post 2"
    refute told =~ "Sealed"
    assert Enum.join(why, " ") =~ "Held-back examples"
    assert Enum.join(why, " ") =~ "1 of them fails on every try."

    assert [%{"case_id" => id}, %{"case_id" => nil}] = run.report["publish"]["worst"]
    assert Enum.find(examples(ctx.suite), &(&1.id == id)).name == "Post 2"

    assert decisions(ctx) == %{
             "Post 1" => 0,
             "Post 2" => 0,
             "Post 3" => 0,
             "Sealed 4" => 1,
             "Sealed 5" => 1
           }
  end

  test "from the tenth decision on the suite asks for new ones, until they are used for training",
       ctx do
    sealed = ctx.suite |> examples() |> Enum.filter(& &1.held)
    for _decision <- 1..9, one <- sealed, do: decided!(one, ctx)
    assert Sealed.worn(worn(ctx)) == nil

    assert %{state: :tried} = try_draft!(ctx, "Write a short title about {{input.about}}", [])
    assert unmarked(Sealed.worn(worn(ctx))) =~ "2 held-back examples have steered 10 decisions."

    for held <- [false, true, false],
        one <- sealed,
        do: MishkaAutomation.hold_eval_case!(one, %{held: held}, opts(ctx))

    assert Sealed.worn(worn(ctx)) == nil
    assert %{"Sealed 4" => 10, "Sealed 5" => 10} = decisions(ctx)
  end

  test "a decision does not change the example, so no answer of the suite becomes old by it",
       ctx do
    changed = changed_at(ctx)
    one = ctx.suite |> examples() |> Enum.find(& &1.held)

    assert %{decisions: 1} = decided!(one, ctx)
    assert changed_at(ctx) == changed

    MishkaAutomation.hold_eval_case!(one, %{held: false}, opts(ctx))
    assert DateTime.after?(changed_at(ctx), changed)
  end

  # Tries a draft that prompts `prompt`; the model writes too long about the mugs `long`.
  defp try_draft!(ctx, prompt, long) do
    ctx.workflow.id
    |> MishkaAutomation.get_workflow!(opts(ctx))
    |> MishkaAutomation.save_draft!(draft("Titles", %{"prompt" => prompt}), opts(ctx))

    answers!(ctx, 10, fn asked ->
      asked =~ "Write freely" and Enum.any?(long, &(asked =~ ~r/mug #{&1}\b/))
    end)

    ctx.suite
    |> Ash.Changeset.for_update(:ask, %{draft: true}, opts(ctx))
    |> Ash.update!()

    tried!(ctx.suite)

    ctx.workflow.id
    |> MishkaAutomation.get_workflow!([load: [:live_version]] ++ opts(ctx))
    |> Publish.look()
  end

  defp decided!(one, ctx) do
    one
    |> Ash.Changeset.for_update(:decided, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()
  end

  defp decisions(ctx), do: Map.new(examples(ctx.suite), &{&1.name, &1.decisions})

  defp changed_at(ctx),
    do:
      Ash.get!(EvalSuite, ctx.suite.id, [load: [:cases_changed_at]] ++ opts(ctx)).cases_changed_at

  defp worn(ctx),
    do: Ash.get!(EvalSuite, ctx.suite.id, [load: [:worn_count]] ++ opts(ctx)).worn_count
end
