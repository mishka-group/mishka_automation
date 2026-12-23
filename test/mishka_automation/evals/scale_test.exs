# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.ScaleTest do
  @moduledoc """
  A suite of 500 examples with three tries each (#328), through the runner's real job: what a run
  costs the database, how much a second run of it reads, and that a stop and a job that dies in
  between lose nothing and ask nothing twice. The subject and the check answer at once
  (`MishkaAutomation.Test.ProbeEvals`), so what is left is the runner's own. Excluded by default;
  run it alone:

      mix test test/mishka_automation/evals/scale_test.exs --include scale

  It prints the time of each run and asserts its queries, which do not move with how busy the
  machine is.
  """

  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult, Evals, EvalSuite}
  alias MishkaAutomation.Evals.Runner
  alias MishkaAutomation.Test.ProbeEvals

  @moduletag :scale
  @moduletag timeout: :infinity

  @examples 500
  @tries 3

  # Three queries for every 20 results: the run's progress, the examples still there, the insert.
  @writes div(@examples, 20) * 3

  setup :automation_site

  setup %{site: site} do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
    suite = suite!(site, "probe.search")

    rows =
      for n <- 1..@examples do
        %{
          suite_id: suite.id,
          site_id: site.id,
          name: "example #{n}",
          input: %{"good" => rem(n, 10) != 0, "n" => n},
          expect: [%{"check" => "probe.says", "must" => false, "options" => %{}}]
        }
      end

    Ash.Seed.seed!(EvalCase, rows)
    asks = :counters.new(1, [:atomics])

    ProbeEvals.play(fn example ->
      :counters.add(asks, 1, 1)
      ProbeEvals.answers(example)
    end)

    %{suite: suite, asks: asks}
  end

  # The reads and writes of every process while `fun` runs: a run's own, its job's and its tries'.
  # The begin and commit around each write of results are not counted.
  defp counted(label, fun) do
    count = :counters.new(1, [:atomics])
    handler = "evals-scale-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:mishka_automation, :repo, :query],
      fn _event, _times, %{query: sql}, count ->
        if sql =~ ~r/^(SELECT|INSERT|UPDATE|DELETE|WITH)/, do: :counters.add(count, 1, 1)
      end,
      count
    )

    {micro, answer} = :timer.tc(fun)
    :telemetry.detach(handler)
    queries = :counters.get(count, 1)
    IO.puts("#{String.pad_trailing(label, 28)} #{div(micro, 1000)} ms  #{queries} queries")
    {answer, queries}
  end

  defp results(suite, run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.select([:case_id])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  test "500 examples with three tries: few queries, and nothing asked twice", ctx do
    IO.puts("\n#{@examples} examples, #{@tries} tries each")
    {run, queries} = counted("the first run", fn -> run!(ctx.suite) end)

    assert %{state: :done, cases: 500, done: 500, passing: 450, tries: 3} = run
    assert :counters.get(ctx.asks, 1) == @examples * @tries
    assert length(results(ctx.suite, run)) == @examples
    assert queries <= @writes + 30

    {again, queries} = counted("compared with it", fn -> run!(ctx.suite) end)
    assert %{state: :done, passing: 450, worse: 0, better: 0, against_id: against} = again
    assert against == run.id
    assert queries <= @writes + 30
  end

  test "a job that dies half way goes on where it was, and a person's stop ends it", ctx do
    {site, suite} = {ctx.site, ctx.suite}

    begun = lose!(suite, 300)
    assert %{state: :running, done: done} = begun
    assert done >= 260 and rem(done, 20) == 0
    :counters.put(ctx.asks, 1, 0)

    {_ran, queries} = counted("the rest of a lost run", fn -> drain!() end)
    assert %{id: id, state: :done, done: 500, passing: 450} = last_run(suite)
    assert id == begun.id
    assert length(results(suite, begun)) == @examples
    assert :counters.get(ctx.asks, 1) == (@examples - done) * @tries
    assert queries <= @writes + 30

    running = lose!(suite, 100)
    MishkaAutomation.stop_eval_run!(running, actor: ctx.admin, tenant: site.id)
    drain!()
    assert %{state: :stopped, done: stopped_at} = Ash.reload!(running, authorize?: false)
    assert length(results(suite, running)) == stopped_at
  end

  # A run whose job dies at the try number `at` of its examples, as a node that goes away leaves it.
  defp lose!(suite, at) do
    test = self()
    answers = :persistent_term.get({ProbeEvals, :play})
    :ok = Evals.ask(suite.subject, suite.site_id, "hand")
    asked = Ash.get!(EvalSuite, suite.id, tenant: suite.site_id, authorize?: false)

    {job, ref} =
      spawn_monitor(fn ->
        receive do
          :go -> Runner.run(asked)
        end
      end)

    Ecto.Adapters.SQL.Sandbox.allow(MishkaAutomation.Repo, test, job)
    seen = :counters.new(1, [:atomics])

    ProbeEvals.play(fn example ->
      :counters.add(seen, 1, 1)
      if :counters.get(seen, 1) == at * @tries, do: Process.exit(job, :kill)
      answers.(example)
    end)

    send(job, :go)
    assert_receive {:DOWN, ^ref, :process, ^job, :killed}
    ProbeEvals.play(answers)
    last_run(suite)
  end
end
