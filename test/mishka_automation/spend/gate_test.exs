# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.GateTest do
  @moduledoc """
  The budget gate's decision (#258), pure: the tightest budget wins, the cheaper model from the
  warning line, a stop at the cap or when the call would pass it.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Job
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Spend.Gate

  doctest Gate

  defp budget(attrs),
    do:
      Map.merge(
        %{
          id: Ecto.UUID.generate(),
          scope: :site,
          period: :month,
          cap: Decimal.new(100),
          warn_at: 80,
          at_limit: :cheaper,
          per_run: nil,
          per_loop: nil
        },
        Map.new(attrs)
      )

  defp line(budget, spent), do: %{budget: budget, spent: Decimal.new("#{spent}")}

  defp decide(lines, worst \\ 0, cheaper? \\ true),
    do: Gate.decide(lines, Decimal.new("#{worst}"), cheaper?: cheaper?)

  test "no budget: the call goes" do
    assert {:go, nil} = decide([])
  end

  test "79, 80, 99 and 100 percent: on track, cheaper, cheaper, held" do
    month = budget(cap: Decimal.new(100))

    assert {:go, %{share: 79, state: :on_track}} = decide([line(month, "79.99")])
    assert {:cheaper, %{share: 80, state: :near}} = decide([line(month, 80)])
    assert {:cheaper, %{share: 99}} = decide([line(month, "99.99")])
    assert {:stop, %{share: 100, state: :held}} = decide([line(month, 100)])
    assert {:stop, %{share: 130}} = decide([line(month, 130)])
  end

  test "the call's worst case counts: it stops a call that would pass the cap, not one that meets it" do
    month = budget(cap: Decimal.new(10))

    assert {:stop, %{after: after_call}} = decide([line(month, "9.50")], "0.51")
    assert Decimal.equal?(after_call, "10.01")
    assert {:cheaper, %{share: 100}} = decide([line(month, "9.50")], "0.50")
    assert {:cheaper, %{share: 80}} = decide([line(month, "7.50")], "0.50")
    assert {:go, _} = decide([line(month, "7.40")], "0.50")
  end

  test "a call that alone could cost more than a whole cap is too big, whatever else holds" do
    month = budget(cap: Decimal.new(10))
    day = budget(period: :day, cap: Decimal.new(2))

    assert {:too_big, %{budget: ^day}} = decide([line(month, 10), line(day, 0)], "2.01")
    assert {:stop, %{budget: ^day}} = decide([line(month, 0), line(day, "0.01")], 2)
    assert {:cheaper, %{budget: ^day}} = decide([line(month, 0), line(day, 0)], 2)
  end

  test "month and day together: the tightest wins" do
    month = budget(cap: Decimal.new(600))
    day = budget(period: :day, cap: Decimal.new(20))

    assert {:stop, %{budget: ^day}} = decide([line(month, 100), line(day, 20)])
    assert {:cheaper, %{budget: ^day, share: 90}} = decide([line(month, 100), line(day, 18)])
    assert {:cheaper, %{budget: ^month, share: 90}} = decide([line(month, 540), line(day, 2)])
    assert {:stop, %{budget: ^month}} = decide([line(month, 600), line(day, 2)])
  end

  test "site, project, workflow and person together: the tightest names the stop" do
    workflow_id = Ecto.UUID.generate()
    site = budget(cap: Decimal.new(600))
    project = budget(scope: :project, scope_id: Ecto.UUID.generate(), cap: Decimal.new(200))
    workflow = budget(scope: :workflow, scope_id: workflow_id, cap: Decimal.new(50))
    person = budget(scope: :person, scope_id: Ecto.UUID.generate(), cap: Decimal.new(40))

    lines = [line(site, 300), line(project, 150), line(workflow, 20), line(person, 10)]
    assert {:go, %{budget: ^project, share: 75}} = decide(lines)

    lines = [line(site, 300), line(project, 150), line(workflow, 45), line(person, 10)]
    assert {:cheaper, %{budget: ^workflow, share: 90}} = decide(lines)

    lines = [line(site, 300), line(project, 150), line(workflow, 45), line(person, 40)]
    assert {:stop, %{budget: ^person}} = decide(lines)

    lines = [line(site, 600), line(project, 10), line(workflow, 1), line(person, 1)]
    assert {:stop, %{budget: ^site}} = decide(lines)
  end

  test "a held budget wins over a nearer share of another, and a day over a month on a tie" do
    month = budget(cap: Decimal.new(100))
    day = budget(period: :day, cap: Decimal.new(10))

    assert {:stop, %{budget: ^day}} = decide([line(month, 99), line(day, 10)])
    assert {:cheaper, %{budget: ^day}} = decide([line(month, 90), line(day, 9)])
  end

  test "a job that may not go cheaper, a judge, stays on its model and stops at the cap only" do
    month = budget(cap: Decimal.new(100))

    assert {:near, %{share: 85}} = decide([line(month, 85)], 0, false)
    assert {:stop, _} = decide([line(month, 100)], 0, false)

    assert {:ok, judge} = Job.fetch("judge")
    assert Plugins.values(judge).cheaper_at_warning == false

    for key <- ["writing", "hardest"] do
      assert {:ok, job} = Job.fetch(key)
      refute Plugins.values(job).cheaper_at_warning
    end

    for key <- ["default", "fast_cheap"] do
      assert {:ok, job} = Job.fetch(key)
      assert Plugins.values(job).cheaper_at_warning
    end
  end

  test "a workflow that forbids the cheaper model stops at 100% only, whichever budget is tightest" do
    site = budget(cap: Decimal.new(100))

    workflow =
      budget(
        scope: :workflow,
        scope_id: Ecto.UUID.generate(),
        cap: Decimal.new(1000),
        at_limit: :hold
      )

    assert {:near, %{budget: ^site}} = decide([line(site, 85), line(workflow, 1)])
    assert {:near, %{budget: ^workflow}} = decide([line(site, 1), line(workflow, 900)])
    assert {:stop, %{budget: ^site}} = decide([line(site, 100), line(workflow, 1)])
    assert {:stop, %{budget: ^workflow}} = decide([line(site, 1), line(workflow, 1000)])
  end

  test "a budget without the cheaper model at its line stays on the model" do
    month = budget(at_limit: :hold)
    assert {:near, _} = decide([line(month, 85)])

    asks = budget(at_limit: :ask)
    assert {:near, _} = decide([line(asks, 85)])
    assert {:stop, _} = decide([line(asks, 100)])
  end

  test "one run is held to the least its budgets give it" do
    wide = budget(per_run: Decimal.new(2), per_loop: 12)
    tight = budget(per_run: Decimal.new("0.50"), per_loop: 3)
    limit = &Gate.run_limit([wide, tight, budget([])], &1)

    assert limit.(%{visit: 3, after: Decimal.new("0.50")}) == nil
    assert limit.(%{visit: 1, after: Decimal.new("0.51")}) == {:per_run, tight}
    assert limit.(%{visit: 1, after: Decimal.new(9)}) == {:per_run, tight}
    assert limit.(%{visit: 4, after: Decimal.new("0.10")}) == {:per_loop, tight}
    assert limit.(%{visit: 4, after: nil}) == {:per_loop, tight}
    assert Gate.run_limit([budget([])], %{visit: 100, after: Decimal.new(9)}) == nil
  end

  test "the worst case: the prompt at the input price and the output cap at the output price" do
    prices = %{input: Decimal.new(3), output: Decimal.new(15)}

    assert Decimal.equal?(Gate.worst(1_000_000, 0, prices), 3)
    assert Decimal.equal?(Gate.worst(1_000, 2_000, prices), "0.033")
    assert Decimal.equal?(Gate.worst(1_000, 2_000, %{input: nil, output: nil}), 0)
    assert Gate.tokens(0) == 0
    assert Gate.tokens(1) == 1
    assert Gate.tokens(8) == 2
    assert Gate.tokens(9) == 3
  end
end
