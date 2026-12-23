# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.FullRunsTest do
  @moduledoc """
  "Run every suite" (#329, `MishkaAutomation.EvalFullRun`) through its real jobs: one suite after the
  other, what its sums hold, how a person stops it, what a suite that cannot run does to it, and
  whose night it is.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  require Ash.Query

  alias MishkaAutomation.{EvalFullRun, EvalResult, EvalRun, EvalSuite, Scope}
  alias MishkaAutomation.Evals.{FullRuns, Night, Overview}
  alias MishkaAutomation.Test.ProbeEvals

  setup :automation_site

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
  end

  setup ctx do
    suites =
      for {subject, goods} <- [{"probe.search", [true, false]}, {"probe.once", [true]}] do
        suite = suite!(ctx.site, subject, runs_on: :always)

        for {good, n} <- Enum.with_index(goods),
            do: example!(suite, "example #{n}", input: %{"good" => good}, expect: ["probe.says"])

        suite
      end

    %{suites: suites}
  end

  defp runs(full) do
    EvalRun
    |> Ash.Query.filter(full_run_id == ^full.id)
    |> Ash.Query.sort(started_at: :asc)
    |> Ash.read!(tenant: full.site_id, authorize?: false)
  end

  defp start(ctx, actor \\ nil),
    do: Scope.create(EvalFullRun, :start, %{}, actor || ctx.admin, ctx.site.id)

  # One turn of the full run's own job.
  defp turn, do: Oban.drain_queue(queue: :automation, with_safety: false)

  # A run of the suite `id` for `full` that began five seconds ago, with a result of each state.
  defp begun!(site, id, full, states) do
    run =
      Ash.Seed.seed!(
        EvalRun,
        %{
          suite_id: id,
          site_id: site.id,
          full_run_id: full.id,
          why: "hand",
          state: :running,
          started_at: DateTime.add(DateTime.utc_now(), -5),
          cases: 12,
          done: length(states)
        },
        tenant: site.id
      )

    for {state, n} <- Enum.with_index(states),
        do:
          Ash.Seed.seed!(
            EvalResult,
            %{
              run_id: run.id,
              site_id: site.id,
              name: "example #{n}",
              state: state,
              passed: state == :pass,
              example_key: "e#{n}",
              checks_key: "c",
              cost: Decimal.new("0.01"),
              asked_at: DateTime.utc_now(),
              ms: 10
            },
            tenant: site.id
          )

    run
  end

  defp fulls(ctx), do: Ash.read!(EvalFullRun, tenant: ctx.site.id, authorize?: false)

  test "its suites run one after the other, and its sums are the sums of their runs", ctx do
    full = full_run!(ctx.site, ctx.admin)
    assert %{state: :done, ran: 2, cases: 3, passing: 2, no_result: 0} = full
    assert [first, second] = runs(full)
    assert DateTime.compare(first.finished_at, second.started_at) != :gt
    assert full.passing == first.passing + second.passing
    assert full.ms == first.ms + second.ms
    assert Enum.all?([first, second], &(&1.by_id == ctx.admin.id and &1.why == "hand"))
  end

  test "a site has one at a time, and a suite with no example is left out", ctx do
    suite!(ctx.site, "knowledge.search")
    {:ok, full} = start(ctx)
    assert Enum.sort(full.suite_ids) == ctx.suites |> Enum.map(& &1.id) |> Enum.sort()
    assert {:error, _running} = start(ctx)
  end

  test "a person stops it: the suite that ended keeps its result, the others are not asked",
       ctx do
    {:ok, full} = start(ctx)
    turn()
    drain!()
    turn()

    {:ok, stopped} = Scope.update(full, :stop, ctx.admin)
    assert stopped.state == :stopped
    turn()
    drain!()

    assert [%{state: :done}] = runs(full)
    assert {:error, _over} = Scope.update(full, :stop, ctx.admin)

    refute EvalSuite
           |> Ash.Query.filter(not is_nil(asked_at))
           |> Ash.exists?(tenant: ctx.site.id, authorize?: false)
  end

  test "stopped while a suite runs, it counts the examples that ran", ctx do
    {:ok, full} = start(ctx)
    turn()
    [first, _second] = full.suite_ids
    begun!(ctx.site, first, full, [:pass, :fail])

    {:ok, _stopped} = Scope.update(full, :stop, ctx.admin)

    assert %{state: :stopped, ran: 0, ended: 1, could_not: 0, cases: 2, passing: 1} =
             now = Overview.full(ctx.admin)

    assert now.ms >= 5_000
    assert Decimal.equal?(now.cost, Decimal.new("0.02"))
  end

  test "a suite that began again counts once, and what its first try cost stays in the sum",
       ctx do
    {:ok, full} = start(ctx)
    [first, _second] = full.suite_ids

    began = begun!(ctx.site, first, full, [:pass, :pass])
    Ash.Seed.update!(began, %{state: :stopped, passing: 2, cost: Decimal.new("0.02"), ms: 5_000})
    again = begun!(ctx.site, first, full, [:pass])
    Ash.Seed.update!(again, %{state: :done, cases: 1, passing: 1, cost: Decimal.new("0.01")})

    assert %{ran: 1, ended: 1, cases: 1, passing: 1} = now = Overview.full(ctx.admin)
    assert Decimal.equal?(now.cost, Decimal.new("0.03"))
  end

  test "a suite that could not run is counted apart from those that ran", ctx do
    [search, _once] = ctx.suites
    ProbeEvals.refuse("probe.search", "Its model does not answer.")
    full = full_run!(ctx.site, ctx.admin)
    assert %{state: :done, ran: 1, ended: 2, could_not: 1, cases: 1, passing: 1} = full
    assert %{state: :failed} = last_run(search)
  end

  test "a suite that goes away while it waits does not hold the others", ctx do
    {:ok, full} = start(ctx)
    [_first, second] = full.suite_ids

    EvalSuite
    |> Ash.get!(second, tenant: ctx.site.id, authorize?: false)
    |> Ecto.Changeset.change()
    |> Application.fetch_env!(:mishka_cms_core, :repo).delete!()

    turn()
    drain!()
    turn()
    assert [%{state: :done}] = fulls(ctx)
  end

  test "who may not write Evals starts none, and who reads one part sums that part alone", ctx do
    reader =
      create_user_with_permissions!(["admin:dashboard:automation:evals"], site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} = start(ctx, reader)

    full = full_run!(ctx.site, ctx.admin)
    assert %{id: id, cases: 3} = Overview.full(reader)
    assert id == full.id

    other =
      create_user_with_permissions!(["admin:dashboard:automation:knowledge"],
        site_id: ctx.site.id
      )

    assert Overview.full(other) == nil
  end

  describe "the night" do
    @two ~U[2026-12-23 02:17:00Z]

    setup ctx do
      zone = Night.zone(ctx.site.id)
      {:ok, local} = DateTime.shift_zone(@two, zone)
      {:ok, _kept} = Night.put(ctx.admin, ctx.site.id, %{on?: true, hour: local.hour})
      :ok
    end

    test "starts at the site's hour, once", ctx do
      :ok = FullRuns.nights(DateTime.add(@two, -1, :hour))
      assert fulls(ctx) == []
      :ok = FullRuns.nights(@two)
      :ok = FullRuns.nights(@two)
      assert [%{why: "night", by_id: nil}] = fulls(ctx)
    end

    test "takes the suites that run each night alone, and none when it is off", ctx do
      [search, once] = ctx.suites
      suite!(ctx.site, "probe.once", runs_on: :hand)
      :ok = FullRuns.nights(@two)
      assert [%{suite_ids: [id]}] = fulls(ctx)
      assert id == search.id
      refute id == once.id

      other = automation_site(%{})
      suite = suite!(other.site, "probe.search", runs_on: :always)
      example!(suite, "one", input: %{"good" => true}, expect: ["probe.says"])
      {:ok, _kept} = Night.put(other.admin, other.site.id, %{on?: false, hour: 2})
      :ok = FullRuns.nights(@two)
      assert fulls(other) == []
    end
  end
end
