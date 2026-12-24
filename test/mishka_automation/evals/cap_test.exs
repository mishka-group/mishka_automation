# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CapTest do
  @moduledoc """
  What a run may cost (#330), through the runner's real job on examples whose price the test names:
  which of them run when not all fit, what is said of the rest, what the night leaves a suite, and
  one example run alone.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.{EvalFullRun, EvalRun, Scope}
  alias MishkaAutomation.Evals.{Month, Night, Sentences}
  alias MishkaAutomation.Test.ProbeEvals

  @says ["probe.says"]

  setup :automation_site

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
  end

  defp priced!(ctx, opts \\ []),
    do: suite!(ctx.site, "probe.priced", Keyword.put_new(opts, :cap, "0.10"))

  # Each example costs what it says it may, and the check asks 0.01 more.
  defp costs(price) do
    ProbeEvals.play(fn example ->
      {:ok, %{data: %{"good" => example.input["good"]}, cost: Decimal.new(price)}}
    end)
  end

  defp kase!(suite, name, good \\ true, worst \\ "0.05"),
    do: example!(suite, name, input: %{"good" => good, "worst" => worst}, expect: @says)

  defp ran(run), do: run |> results() |> Map.keys() |> Enum.sort()

  test "with room for some, those that did not pass come first, then the newest", ctx do
    costs("0.04")
    suite = priced!(ctx, cap: "5")
    for name <- ["a passes", "b fails", "c passes"], do: kase!(suite, name, name =~ "passes")
    assert %{done: 3, left_out: 0} = run!(suite)

    suite = priced!(ctx)
    kase!(suite, "d new")

    # 0.10: the one that failed and the newest fit at their worst, a third does not.
    run = run!(suite)
    assert ran(run) == ["b fails", "d new"]
    assert %{state: :done, done: 2, cases: 2, left_out: 2, passed: false} = run
    assert Decimal.equal?(run.cost, "0.10")

    assert 2 |> Sentences.capped(4) |> unmarked() == "It ran 2 of 4. The cap was reached."
  end

  test "an example is left out for what it may cost, not for what it did cost", ctx do
    costs("0.001")
    suite = priced!(ctx)
    kase!(suite, "a", true, "0.05")
    kase!(suite, "b", true, "0.09")
    kase!(suite, "c", true, "0.20")

    # The dearest is the newest, so first in line; it is passed over. The two others never fit
    # together, but after one the room it did not use takes the other.
    run = run!(suite)
    assert ran(run) == ["a", "b"]
    assert %{done: 2, left_out: 1} = run
    assert Decimal.equal?(run.cost, "0.022")
  end

  test "a cap under one example alone runs none, and says why", ctx do
    suite = priced!(ctx, cap: "0.01")
    kase!(suite, "a")

    assert %{state: :failed, done: 0, failure: why} = run!(suite)
    assert why =~ "One case alone may cost more than this run may."
  end

  test "no cap runs every example, and a subject that costs nothing is never capped", ctx do
    costs("0.04")
    suite = priced!(ctx, cap: nil)
    for n <- 1..4, do: kase!(suite, "case #{n}")
    assert %{done: 4, left_out: 0, passed: true} = run!(suite)

    free = suite!(ctx.site, "probe.search", cap: "0")
    example!(free, "free", input: %{"good" => true}, expect: @says)
    assert %{done: 1, left_out: 0} = run!(free)
  end

  test "in the night a suite has what the night has left", ctx do
    costs("0.04")

    {:ok, _kept} =
      Night.put(ctx.admin, ctx.site.id, %{on?: true, hour: 2, cap: Decimal.new("0.06")})

    suite = priced!(ctx, cap: "5")
    kase!(suite, "a")
    kase!(suite, "b")

    EvalFullRun
    |> Ash.Changeset.for_create(:night, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.create!()

    Oban.drain_queue(queue: :automation, with_safety: false)
    drain!()

    run = last_run(suite)
    assert run.why == "night"
    assert Decimal.equal?(run.cap, "0.06")
    assert %{done: 1, left_out: 1} = run
  end

  # A run of `suite` that cost `cost` at `at`.
  defp paid!(suite, cost, at \\ DateTime.utc_now()) do
    Ash.Seed.seed!(
      EvalRun,
      %{
        suite_id: suite.id,
        site_id: suite.site_id,
        why: "hand",
        state: :apart,
        cost: Decimal.new(cost),
        inserted_at: at
      },
      tenant: suite.site_id
    )
  end

  test "a run takes no more than the month has left, and says so when that is used", ctx do
    costs("0.04")
    :ok = limit!(ctx, 1)
    suite = priced!(ctx, cap: "5")
    kase!(suite, "a")
    kase!(suite, "b")

    # What an earlier month cost is not this month's.
    paid!(suite, "40", DateTime.add(DateTime.utc_now(), -40, :day))
    paid!(suite, "0.94")
    assert Decimal.equal?(Month.left(ctx.site.id), "0.06")

    assert %{done: 1, left_out: 1, about: %{"month" => "1"}} = run = run!(suite)

    assert run |> Sentences.ended_early() |> unmarked() ==
             "It ran 1 of 2. The $1 that evals may spend in a month is used."

    paid!(suite, "2")
    assert Month.used_up?(ctx.site.id)

    assert %{state: :failed, done: 0, failure: "The $1 that evals may spend in a month is used."} =
             run!(suite)

    free = suite!(ctx.site, "probe.search")
    example!(free, "free", input: %{"good" => true}, expect: @says)
    assert %{done: 1, left_out: 0} = run!(free)
  end

  defp limit!(ctx, dollars) do
    {:ok, _kept} =
      MishkaCmsCore.Settings.put("automation.evals.month_cap", dollars, site_id: ctx.site.id)

    :ok
  end

  test "one example run alone is never the suite's result", ctx do
    ProbeEvals.play(fn example -> {:ok, %{data: %{"good" => example.input["good"]}}} end)
    suite = priced!(ctx)
    _good = kase!(suite, "good")
    bad = kase!(suite, "bad", false)

    all = run!(suite)
    assert %{state: :done, passing: 1, cases: 2} = all

    {:ok, _asked} = Scope.update(suite, :ask, %{case_id: bad.id}, ctx.admin)
    drain!()

    alone = last_run(suite)
    assert alone.id != all.id
    assert %{state: :apart, cases: 1, passing: 0} = alone
    assert ran(alone) == ["bad"]

    assert %{against_id: id} = run!(suite)
    assert id == all.id
  end
end
