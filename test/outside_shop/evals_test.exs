# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.EvalsTest do
  @moduledoc """
  An extension's own suite through the door the core's Knowledge uses (#328): a subject, a source,
  a check, a report and a gate, one module each, run by the same job, with nothing of Automation
  changed for them.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  setup :automation_site

  setup do
    :ok = plug_in(:eval_subjects, OutsideShop.Evals.Hooks.Subjects)
    :ok = plug_in(:checks, OutsideShop.Evals.Hooks.Checks)
    on_exit(&OutsideShop.reset/0)
  end

  test "an example a person writes is run by the shop's subject and read by its check", ctx do
    suite = suite!(ctx.site, "outside_shop.search")
    expect = [{"outside_shop.in_stock", %{least: 1}}]
    example!(suite, "raincoat", input: %{"words" => "raincoat"}, expect: expect)
    example!(suite, "red shoes", input: %{"words" => "red shoes"}, expect: expect)

    run = run!(suite)

    assert %{state: :done, cases: 2, passing: 1, passed: false, tries: 1} = run
    assert %{about: %{"ranking" => "name"}} = run
    assert_example(run, "raincoat", state: :pass, measure: 7.0)

    assert_example(run, "red shoes",
      state: :fail,
      reason: "Red running shoes came first, with 0 in stock.",
      evidence: %{name: "Red running shoes", stock: 0}
    )
  end

  test "an example its subject or its check cannot read is refused with a sentence", ctx do
    suite = suite!(ctx.site, "outside_shop.search")

    for {input, check, options, sentence} <- [
          {%{}, "outside_shop.in_stock", %{}, "Write what the customer types."},
          {%{"words" => "hat"}, "nobody.has_it", %{}, "is not installed now"},
          {%{"words" => "hat"}, "outside_shop.in_stock", %{least: 0}, "cannot read these options"}
        ] do
      assert_raise Ash.Error.Invalid, ~r/#{sentence}/, fn ->
        example!(suite, "refused", input: input, expect: [{check, options}])
      end
    end
  end

  test "each example it ships can tell good work from none", ctx do
    {:ok, examples} = OutsideShop.Evals.Shipped.offer(nil)
    assert_baselines(examples, %{site_id: ctx.site.id})
  end

  test "its shipped examples, its report and its gate need no line of Automation", ctx do
    :ok = plug_in(:eval_sources, OutsideShop.Evals.Hooks.Sources)
    :ok = plug_in(:eval_reports, OutsideShop.Evals.Hooks.Reports)
    :ok = plug_in(:eval_gates, OutsideShop.Evals.Hooks.Gates)
    suite = suite!(ctx.site, "outside_shop.search", bar: 100)

    run = run!(suite)

    assert ["leather", "raincoat", "red shoes"] ==
             suite |> examples() |> Enum.map(& &1.name) |> Enum.sort()

    assert [%{origin: :plugin, source: "outside_shop.shipped"} | _rest] = examples(suite)

    assert %{passing: 2, gates: gates} = run
    assert gates == %{}
    said = MishkaAutomation.Evals.said(run, suite)
    assert said["outside_shop.stock"] == ["11 of what came first can be bought."]
    assert Enum.map(said["range"], &unmarked/1) |> hd() =~ "2 of 3 passed."

    run = run!(suite, why: "ranking", for: %{"ranking" => "stock"})

    assert %{passing: 3, better: 1, worse: 0} = run
    assert %{"outside_shop.ranking" => %{"said" => "open"}} = run.gates
    assert_example(run, "red shoes", state: :pass, change: :fixed)
    assert OutsideShop.ranking() == "stock"

    for part <- [OutsideShop.Evals.Shipped, OutsideShop.Evals.Stock, OutsideShop.Evals.Ranking] do
      assert_part(run, part)
    end
  end
end

defmodule OutsideShop.Evals.InStockTest do
  use MishkaAutomation.Test.CheckCase,
    check: OutsideShop.Evals.InStock,
    options: %{least: 2},
    pass: %{products: [%{name: "Hat", stock: 3}]},
    fail: %{products: [%{name: "Hat", stock: 1}]},
    no_result: %{answer: "Try again later."}
end
