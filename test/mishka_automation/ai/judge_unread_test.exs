# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.JudgeUnreadTest do
  @moduledoc "A judge's answer nobody can read gives no verdict, and says what it cost."
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Evals.{Material, Written}
  alias MishkaAutomation.AI.Judge.{Bench, Rule}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.AI

  @rule "It is kind."

  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    turn = {:object, %{"why" => "Hm.", "words" => "", "verdict" => "maybe"}}

    %{models: models} =
      AI.provider!(
        AI.stand_in!([turn, turn]),
        [models: ["judge-a"], prices: %{"judge-a" => {"1", "2"}}, fallback: false] ++ opts
      )

    [job: "judge", model_id: models["judge-a"].id, effort: :low]
    |> Kernel.++(opts)
    |> Generator.model_job()
    |> Generator.generate()

    :ok
  end

  test "its cost is said with why there is none", %{site: site} do
    assert {:ok, judge} = site.id |> Bench.of() |> Bench.pick([])

    material = Material.of(%{"text" => "Hello."}, "Say hello.")
    assert {:error, sentence, cost} = Rule.ask(judge, @rule, material, site.id)
    assert sentence == "The judge gave no answer that can be read."
    assert cost > 0

    context = %{site_id: site.id, example: %{input: %{"start" => "Say hello."}}}
    context = Map.put(context, :prepared, Written.prepare(context))

    assert %{status: :no_result, cost: ^cost} =
             Written.grade(%{data: %{"text" => "Hello."}}, %{rule: @rule}, context)
  end
end
