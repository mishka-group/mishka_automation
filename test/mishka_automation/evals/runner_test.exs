# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.RunnerTest do
  @moduledoc """
  The runner of every suite (#328) through its real job, on a subject and a check whose answers
  each test decides (`MishkaAutomation.Test.ProbeEvals`): how a try and an example end, what is
  kept, what two runs may be compared on, what is reused, and what a stop, a lost node, a changed
  version and a broken plugin leave behind.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, Evals, EvalSuite}
  alias MishkaAutomation.Evals.{Gate, Runner}
  alias MishkaAutomation.Test.ProbeEvals
  alias MishkaAutomationWeb.Evals.Words

  doctest Runner

  @says ["probe.says"]
  @engine %{private: %{ash_oban?: true}}

  setup :automation_site

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
  end

  defp examples!(suite, count, input \\ %{"good" => true}) do
    for n <- 1..count do
      name = "example #{String.pad_leading(to_string(n), 3, "0")}"
      example!(suite, name, input: input, expect: @says)
    end
  end

  defp row(suite),
    do: Ash.get!(EvalSuite, suite.id, tenant: suite.site_id, authorize?: false)

  defp runs(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  describe "how an example ends" do
    @tag :capture_log
    test "every way a try, a check and an example can end is kept with why", ctx do
      turns = :counters.new(1, [])

      ProbeEvals.play(fn
        %{name: "unsteady"} ->
          :counters.add(turns, 1, 1)
          {:ok, %{data: %{good: :counters.get(turns, 1) > 1}}}

        %{name: "not here"} ->
          {:no_result, "What it asks is not here."}

        %{name: "slow"} ->
          receive do: (:never -> :ok)

        %{name: "broken"} ->
          raise "a secret detail"

        %{name: "odd"} ->
          :odd

        example ->
          {:ok, %{data: example.input, cost: Decimal.new("0.10")}}
      end)

      suite = suite!(ctx.site, "probe.search")

      for {name, input} <- %{
            "passes" => %{"good" => true},
            "fails" => %{"good" => false},
            "cannot be read" => %{"none" => "The answer was empty."},
            "breaks the check" => %{"raise" => "boom"},
            "odd for the check" => %{"odd" => "yes"},
            "unsteady" => %{},
            "not here" => %{},
            "slow" => %{},
            "broken" => %{},
            "odd" => %{}
          },
          do: example!(suite, name, input: input, expect: @says)

      run = run!(suite)

      assert %{state: :done, tries: 3, cases: 10, done: 10} = run
      assert %{passing: 1, unsteady: 1, no_result: 7, passed: false} = run
      assert Decimal.equal?(run.cost, "1.59")

      passes = assert_example(run, "passes", state: :pass, passed: true, change: nil)

      assert [%{"try" => 1, "status" => "pass", "outcome" => %{"good" => true}}, _, _] =
               passes.tries

      assert length(passes.verdicts) == 3
      assert Decimal.equal?(passes.cost, "0.33")

      assert_example(run, "fails", state: :fail, reason: "It did not pass.")
      assert_example(run, "unsteady", state: :unsteady, passed: false)
      assert_example(run, "cannot be read", state: :no_result, reason: "The answer was empty.")
      assert_example(run, "not here", state: :no_result, reason: "What it asks is not here.")

      assert_example(run, "slow",
        state: :no_result,
        check: "probe.search",
        reason: "It took longer than its 1 seconds."
      )

      for {name, module} <- [
            {"breaks the check", ProbeEvals.Says},
            {"odd for the check", ProbeEvals.Says},
            {"broken", ProbeEvals.Search},
            {"odd", ProbeEvals.Search}
          ],
          do: assert_example(run, name, state: :no_result, reason: "#{inspect(module)} failed.")

      refute inspect(run) =~ "a secret detail"
      assert %{"of" => 3, "no_result" => 7, "unsteady" => 1} = run.report["range"]
    end

    test "what a try cost is counted when it is a model answer's plain number", ctx do
      ProbeEvals.play(fn example -> {:ok, %{data: example.input, cost: 0.00002745}} end)
      suite = suite!(ctx.site, "probe.search")
      example!(suite, "passes", input: %{"good" => true}, expect: @says)

      run = run!(suite)
      assert_example(run, "passes", state: :pass)
      assert Decimal.equal?(run.cost, "0.03008235")
    end

    test "a try with no result costs what it asked all the same", ctx do
      why = "The step stopped after its second call."
      ProbeEvals.play(fn _example -> {:no_result, why, %{cost: Decimal.new("0.02")}} end)
      suite = suite!(ctx.site, "probe.priced", tries: 1)
      example!(suite, "stopped", input: %{"worst" => "0.05"}, expect: @says)

      run = run!(suite)
      assert_example(run, "stopped", state: :no_result)
      assert Decimal.equal?(run.cost, "0.02")
      refute run.unpriced

      ProbeEvals.play(fn _example -> {:no_result, why, %{unpriced: true}} end)
      assert %{cost: nil, unpriced: true} = run!(suite)
    end

    @tag :capture_log
    test "a call nobody answered counts as the most its try may cost", ctx do
      suite = suite!(ctx.site, "probe.priced", tries: 1)
      example!(suite, "open", input: %{"worst" => "0.05"}, expect: @says)

      for answer <- [
            fn _example -> {:no_result, "In no time.", %{open: true}} end,
            fn _example ->
              {:no_result, "In no time.", %{open: true, cost: Decimal.new("0.01")}}
            end,
            fn _example -> exit(:killed) end
          ] do
        ProbeEvals.play(answer)
        assert Decimal.equal?(run!(suite).cost, "0.05")
      end

      # What is known already is more than the plan said, so it stands.
      ProbeEvals.play(fn _example ->
        {:ok, %{data: %{}, cost: Decimal.new("0.07"), open: true}}
      end)

      assert Decimal.equal?(run!(suite).cost, "0.08")
    end

    test "a check that went away since is no result, and says which", ctx do
      suite = suite!(ctx.site, "probe.search")
      [example] = examples!(suite, 1)

      example
      |> Ecto.Changeset.change(
        expect: [%{"check" => "gone.check", "options" => %{}, "must" => false}]
      )
      |> MishkaAutomation.Repo.update!()

      assert %{no_result: 1, passed: false} = run = run!(suite)

      assert_example(run, "example 001",
        state: :no_result,
        reason: "The check gone.check is not installed now."
      )
    end

    test "a suite whose subject is not installed fails with a sentence", ctx do
      suite = suite!(ctx.site, "probe.search")

      suite
      |> Ecto.Changeset.change(subject: "gone.subject")
      |> MishkaAutomation.Repo.update!()

      assert %{state: :failed, failure: "What this suite tests is not installed now."} =
               run!(%{suite | subject: "gone.subject"})
    end

    test "an outcome is kept with its secrets hidden and its size held, and read whole", ctx do
      long = String.duplicate("long ", 20_000)

      ProbeEvals.play(fn _example ->
        {:ok, %{data: %{good: true, api_key: "sk-ant-abcdef", answer: long}}}
      end)

      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 1)
      result = suite |> run!() |> assert_example("example 001", state: :pass)

      assert [%{"cut" => true, "outcome" => %{"api_key" => "[hidden]", "answer" => answer}}] =
               result.tries

      assert String.length(answer) < 1_100
      refute inspect(result) =~ "sk-ant-abcdef"
    end
  end

  describe "against the run before" do
    test "only examples measured the same way are compared, the rest are counted with why", ctx do
      suite = suite!(ctx.site, "probe.search")

      for {name, input} <- [
            {"breaks", %{"good" => true}},
            {"is fixed", %{"good" => false}},
            {"stays", %{"good" => true}},
            {"is edited", %{"good" => true}},
            {"has no result", %{"good" => true}}
          ],
          do: example!(suite, name, input: input, expect: @says)

      first = run!(suite)
      assert %{against_id: nil, worse: 0, better: 0} = first
      refute first.report["comparison"]

      [edited] = Enum.filter(examples(suite), &(&1.name == "is edited"))
      MishkaAutomation.edit_eval_case!(edited, %{input: %{"good" => false}}, opts(ctx))
      example!(suite, "is new", input: %{"good" => true}, expect: @says)

      ProbeEvals.play(fn
        %{name: "breaks"} -> {:ok, %{data: %{good: false}}}
        %{name: "is fixed"} -> {:ok, %{data: %{good: true}}}
        %{name: "has no result"} -> {:no_result, "The provider was away."}
        example -> {:ok, %{data: example.input}}
      end)

      second = run!(suite)
      assert %{worse: 1, better: 1} = second
      assert second.against_id == first.id

      for {name, change} <- [
            {"breaks", :broke},
            {"is fixed", :fixed},
            {"stays", :same},
            {"is edited", :edited},
            {"is new", :new},
            {"has no result", :no_result}
          ],
          do: assert_example(second, name, change: change)

      assert second.report["comparison"] == %{
               "broke" => 1,
               "fixed" => 1,
               "of" => 3,
               "left_out" => %{"edited" => 1, "new" => 1, "no_result" => 1}
             }

      assert [changed, left_out] = Evals.said(second, suite)["comparison"]
      assert unmarked(changed) =~ "1 got worse, 1 got better."

      assert unmarked(left_out) ==
               "Not compared: 3 (1 new since, 1 edited since, 1 with no result)."
    end

    test "a stricter version of a check, or another number of tries, compares nothing", ctx do
      suite = suite!(ctx.site, "probe.search")
      examples!(suite, 2)
      run!(suite)

      ProbeEvals.check_version("2")
      ProbeEvals.play(fn _example -> {:ok, %{data: %{good: false}}} end)
      run = run!(suite)
      assert %{passing: 0, worse: 0} = run
      assert %{"of" => 0, "left_out" => %{"checks" => 2}} = run.report["comparison"]

      assert "No example could be compared." = hd(Evals.said(run, suite)["comparison"])

      run |> Ecto.Changeset.change(tries: 1) |> MishkaAutomation.Repo.update!()
      ProbeEvals.play(&ProbeEvals.answers/1)
      run = run!(suite)
      assert %{passing: 2, better: 0} = run
      assert %{"left_out" => %{"tries" => 2}} = run.report["comparison"]
    end

    test "the same version is not asked again where the subject is repeatable", ctx do
      asked = :counters.new(1, [])

      ProbeEvals.play(fn example ->
        :counters.add(asked, 1, 1)
        {:ok, %{data: example.input}}
      end)

      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 3)
      first = run!(suite)
      assert :counters.get(asked, 1) == 3
      example!(suite, "one more", input: %{"good" => true}, expect: @says)

      second = run!(suite)
      assert :counters.get(asked, 1) == 4
      assert %{cases: 4, passing: 4, reused: 3, reused_from: %DateTime{}} = second
      result = assert_example(second, "example 001", state: :pass, change: :same, tries: [])
      assert result.reused_id == results(first)["example 001"].id
      assert result.asked_at == results(first)["example 001"].asked_at

      assert Enum.any?(
               Evals.said(second, suite)["range"],
               &(unmarked(&1) =~ "1 were asked now, 3 did not change")
             )

      third = run!(suite)
      assert results(third)["example 001"].reused_id == result.reused_id

      ProbeEvals.version("2")
      assert %{reused: 0} = run!(suite)
      assert :counters.get(asked, 1) == 8
    end
  end

  describe "a night" do
    setup ctx do
      asked = :counters.new(1, [])

      ProbeEvals.play(fn example ->
        :counters.add(asked, 1, 1)
        {:ok, %{data: example.input}}
      end)

      suite = suite!(ctx.site, "probe.search")
      examples!(suite, 2)
      Map.merge(ctx, %{suite: suite, night: fn -> night!(suite, asked) end})
    end

    # The night's run and how many tries it asked.
    defp night!(suite, asked) do
      before = :counters.get(asked, 1)
      run = run!(suite, why: "night")
      {run, :counters.get(asked, 1) - before}
    end

    test "with nothing changed asks nothing and keeps the last result", ctx do
      assert {%{passing: 2, reused: 0} = first, 6} = ctx.night.()
      assert {%{passing: 2, reused: 2, passed: true, cost: nil} = second, 0} = ctx.night.()
      assert {%{reused: 2, reused_from: from}, 0} = ctx.night.()

      asked_at = Enum.map(results(first), fn {_name, result} -> result.asked_at end)
      assert from == Enum.min(asked_at, DateTime)
      assert Words.kept(second) =~ "The last result is kept."
      assert Words.kept(first) == nil
      assert %{reused: 0} = run!(ctx.suite)
    end

    test "asks the whole suite when an example, a check or what it tests changed", ctx do
      assert {_first, 6} = ctx.night.()
      example!(ctx.suite, "one more", input: %{"good" => true}, expect: @says)
      assert {%{reused: 0}, 9} = ctx.night.()
      assert {%{reused: 3}, 0} = ctx.night.()

      ProbeEvals.check_version("2")
      assert {%{reused: 0}, 9} = ctx.night.()
      ProbeEvals.version("2")
      assert {%{reused: 0}, 9} = ctx.night.()
    end

    test "asks on the seventh day although nothing changed", ctx do
      assert {_first, 6} = ctx.night.()
      assert {%{reused: 2}, 0} = ctx.night.()

      # The second night kept the time its answers were given.
      for {_name, result} <- results(last_run(ctx.suite)) do
        week_ago = DateTime.add(result.asked_at, -7, :day)
        result |> Ecto.Changeset.change(asked_at: week_ago) |> MishkaAutomation.Repo.update!()
      end

      assert {%{reused: 0}, 6} = ctx.night.()
      assert {%{reused: 2}, 0} = ctx.night.()
    end
  end

  describe "a run that does not finish" do
    setup do
      :ok = plug_in(:eval_gates, ProbeEvals.Gates)
      ProbeEvals.tell(self())
    end

    test "a person stops it: what ran stays, no gate opens and nothing is compared with it",
         ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 25)
      full = run!(suite)

      :ok = Evals.ask("probe.once", ctx.site.id, "try", %{"version" => "2"})
      {job, down, try} = started!(suite, "example 025")
      [run] = Enum.filter(runs(suite), &(&1.state == :running))
      assert {:ok, %{state: :stopped}} = MishkaAutomation.stop_eval_run(run, opts(ctx))
      send(try, :go)
      assert_receive {:DOWN, ^down, :process, ^job, :normal}

      run = last_run(suite)
      assert %{state: :stopped, done: 20, cases: 25, passed: nil, report: %{}} = run
      assert run.failure == "A person stopped it."
      assert map_size(results(run)) == 20
      assert %{passing: 20, no_result: 0} = run
      assert run.ms > 0

      assert %{"said" => "not_checked", "why" => why} = run.gates["probe.change"]
      assert why == "Not checked: it ended after 20 of 25. A person stopped it."
      assert_received {:settled, :stopped, {:not_checked, ^why}}

      assert %{id: id} = Evals.read_suite(ctx.admin, "probe.once", ctx.site.id).last_run
      assert id == full.id
      assert {:error, %Ash.Error.Invalid{}} = MishkaAutomation.stop_eval_run(run, opts(ctx))

      ProbeEvals.play(&ProbeEvals.answers/1)
      assert %{state: :done, against_id: ^id} = run!(suite)
    end

    test "a lost node leaves it running, and the next job runs only what has no result", ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 25)
      :ok = Evals.ask("probe.once", ctx.site.id, "hand")
      lose!(suite, "example 025")

      assert [%{state: :running, done: 20} = lost] = runs(suite)

      asked = :counters.new(1, [])

      ProbeEvals.play(fn example ->
        :counters.add(asked, 1, 1)
        {:ok, %{data: example.input}}
      end)

      drain!()
      assert [%{state: :done, cases: 25, done: 25, passing: 25} = run] = runs(suite)
      assert run.id == lost.id
      assert :counters.get(asked, 1) == 5
      assert row(suite).asked_at == nil
    end

    test "another version by then ends it as stopped, and one begins for the same reason", ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 21)
      :ok = Evals.ask("probe.once", ctx.site.id, "night")
      lose!(suite, "example 021")

      ProbeEvals.play(&ProbeEvals.answers/1)
      ProbeEvals.version("3")
      drain!()

      assert [stopped, run] = runs(suite)
      assert %{state: :stopped, failure: "What it tests changed while it ran."} = stopped
      assert stopped.passing == 20
      assert %{state: :done, why: "night", version: "3", cases: 21, against_id: nil} = run
    end

    test "a job that failed after its tries ends its run as failed", ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 21)
      :ok = Evals.ask("probe.once", ctx.site.id, "try", %{"version" => "9"})
      lose!(suite, "example 021")

      suite
      |> row()
      |> Ash.Changeset.for_update(:run_failed, %{error: "gone"}, authorize?: false)
      |> Ash.update!()

      assert [%{state: :failed, failure: "It stopped with an error. Run it again."} = run] =
               runs(suite)

      assert %{"probe.change" => %{"said" => "not_checked"}} = run.gates
      assert_received {:settled, :failed, {:not_checked, _why}}
    end

    test "a long run works one slice at a time and comes back for the rest", ctx do
      old = Application.get_env(:mishka_automation, :engine, [])
      on_exit(fn -> Application.put_env(:mishka_automation, :engine, old) end)
      Application.put_env(:mishka_automation, :engine, slice_seconds: 0)
      ref = watch_telemetry([[:mishka_cms, :automation_evals, :run, :stop]])

      suite = suite!(ctx.site, "probe.search")
      examples!(suite, 3)

      assert %{state: :done, cases: 3, passing: 3} = run!(suite)
      assert [_one] = runs(suite)

      for outcome <- [:later, :later, :passed],
          do:
            assert_received(
              {[:mishka_cms, :automation_evals, :run, :stop], ^ref, _counts,
               %{outcome: ^outcome, subject: "probe.search"}}
            )
    end

    test "one asked while it runs begins after it", ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 1)

      ProbeEvals.play(fn example ->
        if :counters.get(once(), 1) == 0 do
          :counters.add(once(), 1, 1)
          :ok = Evals.ask("probe.once", ctx.site.id, "night")
        end

        {:ok, %{data: example.input}}
      end)

      run!(suite)
      assert [%{why: "hand", state: :done}, %{why: "night", state: :done}] = runs(suite)
    end
  end

  describe "a gate" do
    setup do
      :ok = plug_in(:eval_gates, ProbeEvals.Gates)
      ProbeEvals.tell(self())
    end

    test "opens, stops, or is not checked when what gave no result could decide it", ctx do
      suite = suite!(ctx.site, "probe.once", bar: 50)
      examples!(suite, 1)
      example!(suite, "other", input: %{}, expect: @says)

      for {other, version, said} <- [
            {fn -> {:ok, %{data: %{good: true}}} end, "2", :open},
            {fn -> {:no_result, "Away."} end, "3", :open}
          ] do
        ProbeEvals.version(version)

        ProbeEvals.play(fn
          %{name: "other"} -> other.()
          example -> {:ok, %{data: example.input}}
        end)

        run!(suite, for: %{"version" => version})
        assert_received {:settled, :done, {^said, "The bar was read."}}
      end

      assert %{gates: gates} = run!(suite)
      assert gates == %{}
    end

    test "is at its bar only when what gave no result cannot change it" do
      for {passing, none, bar, said} <- [
            {9, 1, 90, :open},
            {7, 1, 90, :stop},
            {8, 1, 90, :not_checked},
            {8, 2, 90, :not_checked},
            {0, 10, 90, :not_checked},
            {10, 0, 100, :open}
          ] do
        run = %{cases: 10, passing: passing, no_result: none, bar: bar}
        assert Gate.at_bar(run) == said, "#{inspect(run)} is #{Gate.at_bar(run)}"
      end

      assert Gate.at_bar(%{cases: 0, passing: 0, no_result: 0, bar: 90}) == :not_checked
    end
  end

  describe "what stays" do
    test "an example that is removed leaves its result under its name", ctx do
      suite = suite!(ctx.site, "probe.once")
      [example] = examples!(suite, 1)
      run = run!(suite)
      MishkaAutomation.remove_eval_case!(example, opts(ctx))

      assert %{"example 001" => %{case_id: id, state: :pass}} = results(run)
      assert id == example.id
      assert %{state: :done, cases: 0, passed: false, against_id: against} = run!(suite)
      assert against == run.id
    end

    test "a removed example comes back with its history, and is gone after the site's days",
         ctx do
      suite = suite!(ctx.site, "probe.once")
      [back, gone] = examples!(suite, 2)
      _run = run!(suite)
      removed = &MishkaAutomation.remove_eval_case!(&1, [return_destroyed?: true] ++ opts(ctx))
      count = fn -> Ash.load!(suite, :cases_count, authorize?: false).cases_count end

      [back, gone] = Enum.map([back, gone], removed)
      assert count.() == 0
      assert Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false) == []

      %{id: id} = MishkaAutomation.bring_back_eval_case!(back, opts(ctx))

      assert %{last_result: %{state: :pass}} =
               Ash.get!(EvalCase, id,
                 tenant: ctx.site.id,
                 authorize?: false,
                 load: [:last_result]
               )

      # Its name is free while it is away, and taken once another example has it.
      Ash.create!(
        EvalCase,
        %{suite_id: suite.id, name: gone.name, input: gone.input, expect: gone.expect},
        [action: :add] ++ opts(ctx)
      )

      assert {:error, %Ash.Error.Invalid{}} =
               MishkaAutomation.bring_back_eval_case(gone, opts(ctx))

      purge = fn ->
        EvalResult
        |> Ash.ActionInput.for_action(:purge, %{}, tenant: ctx.site.id, context: @engine)
        |> Ash.run_action!()
      end

      kept = fn ->
        length(
          Ash.read!(Ash.Query.for_read(EvalCase, :removed),
            tenant: ctx.site.id,
            authorize?: false
          )
        )
      end

      gone
      |> Ecto.Changeset.change(removed_at: DateTime.add(DateTime.utc_now(), -89, :day))
      |> MishkaAutomation.Repo.update!()

      assert {purge.(), kept.()} == {0, 1}

      {:ok, _days} =
        MishkaCmsCore.Settings.put("automation.evals.case_keep_days", 30, site_id: ctx.site.id)

      assert {purge.(), kept.()} == {1, 0}
      assert count.() == 2
    end

    test "results older than the site keeps them go, their runs and newer ones stay", ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 2)
      old = run!(suite)

      EvalResult
      |> Ash.Query.filter(run_id == ^old.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.each(
        &(&1
          |> Ecto.Changeset.change(inserted_at: DateTime.add(DateTime.utc_now(), -366, :day))
          |> MishkaAutomation.Repo.update!())
      )

      new = run!(suite)

      assert 2 =
               EvalResult
               |> Ash.ActionInput.for_action(:purge, %{}, tenant: ctx.site.id, context: @engine)
               |> Ash.run_action!()

      assert results(old) == %{}
      assert map_size(results(new)) == 2
      assert [%{passing: 2, report: %{"range" => _}}, _new] = runs(suite)
    end

    test "deleting the suite's site or the run takes the outcomes with it", ctx do
      suite = suite!(ctx.site, "probe.once")
      examples!(suite, 1)
      run!(suite)
      MishkaAutomation.Repo.delete!(suite)

      for resource <- [EvalCase, EvalRun, EvalResult],
          do: assert(Ash.read!(resource, tenant: ctx.site.id, authorize?: false) == [])
    end
  end

  defp once do
    case :persistent_term.get({__MODULE__, :once}, nil) do
      nil ->
        counter = :counters.new(1, [])
        :persistent_term.put({__MODULE__, :once}, counter)
        counter

      counter ->
        counter
    end
  end

  describe "work that takes longer than a try" do
    # What is done is `:persistent_term`-free: a table of this test, which every try reads.
    setup do
      :ok = ProbeEvals.tell(self())
      done = :ets.new(:done, [:public])
      test = self()

      ProbeEvals.play(fn example ->
        send(test, {:asked, example.name, example.asked})

        case :ets.lookup(done, example.name) do
          [{_name, good?, cost}] ->
            {:ok, %{data: %{good: good?}, cost: Decimal.new(cost), ms: 90_000}}

          [] ->
            {:later, if(example.name == "example 003", do: 20, else: 45)}
        end
      end)

      %{over: fn name, good?, cost -> :ets.insert(done, {name, good?, cost}) end}
    end

    defp turn!(suite), do: suite |> row() |> Runner.run()

    defp asked_now(names \\ []) do
      receive do
        {:asked, name, %{try: 1, tries: 1, run_id: _id}} -> asked_now([name | names])
      after
        0 -> Enum.sort(names)
      end
    end

    test "is asked again later, two at a time, and written once it is over", ctx do
      suite = suite!(ctx.site, "probe.slow")
      examples!(suite, 3)
      :ok = Evals.ask("probe.slow", ctx.site.id, "hand")

      assert {:waits, 20} = turn!(suite)
      assert [first, _second] = asked_now()
      assert [%{state: :running, done: 0, about: %{"waiting" => [_, _]}}] = runs(suite)

      ctx.over.(first, true, "0.10")
      assert {:waits, _seconds} = turn!(suite)

      # The place of the one that is over goes to the third, and the second is not lost.
      assert ["example 001", "example 002", "example 003"] = asked_now()
      assert [%{done: 1, about: %{"waiting" => [_, _]}}] = runs(suite)

      for n <- 1..3, do: ctx.over.("example 00#{n}", true, "0.10")

      assert :ended = turn!(suite)
      assert [%{id: id, state: :done, passing: 3, cost: cost}] = runs(suite)
      assert Decimal.equal?(cost, "0.33")
      assert_received {:dropped, ^id}

      for {_name, result} <- results(last_run(suite)), do: assert(result.ms == 90_000)
    end

    test "holds the most it may cost while it goes on", ctx do
      suite = suite!(ctx.site, "probe.slow", cap: Decimal.new(3))
      examples!(suite, 2, %{"good" => true, "worst" => "2"})
      :ok = Evals.ask("probe.slow", ctx.site.id, "hand")

      assert {:waits, _seconds} = turn!(suite)
      assert [one] = asked_now()

      # It cost much less than it might have, so the other fits now.
      ctx.over.(one, true, "0.20")
      assert {:waits, _seconds} = turn!(suite)
      assert ["example 001", "example 002"] = asked_now()
    end

    test "is dropped when a person stops the run", ctx do
      suite = suite!(ctx.site, "probe.slow")
      examples!(suite, 1)
      :ok = Evals.ask("probe.slow", ctx.site.id, "hand")
      assert {:waits, 45} = turn!(suite)
      [%{id: id} = run] = runs(suite)

      run |> Ash.Changeset.for_update(:stop, %{}, opts(ctx)) |> Ash.update!()
      assert_received {:dropped, ^id}
      assert :nothing = turn!(suite)
    end
  end

  setup do
    on_exit(fn -> :persistent_term.erase({__MODULE__, :once}) end)
  end

  # Runs the suite as its job does, in a process of its own, up to where `name` is asked and the
  # first twenty results are written.
  defp started!(suite, name) do
    test = self()
    topic = "automation:eval_run:#{suite.site_id}:changed"
    :ok = Application.fetch_env!(:mishka_cms_core, :endpoint).subscribe(topic)

    ProbeEvals.version("2")

    ProbeEvals.play(fn
      %{name: ^name} ->
        send(test, {:at, self()})
        receive do: (:go -> {:no_result, "Nobody waits for it."})

      example ->
        {:ok, %{data: example.input}}
    end)

    {job, down} =
      spawn_monitor(fn ->
        Process.put(:"$callers", [test])
        suite |> row() |> Runner.run()
      end)

    assert_receive {:at, try}
    assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %{state: :running, done: 20}}}
    {job, down, try}
  end

  # What a node that goes away leaves.
  defp lose!(suite, name) do
    {job, down, try} = started!(suite, name)
    Process.exit(job, :kill)
    assert_receive {:DOWN, ^down, :process, ^job, :killed}
    send(try, :go)
  end
end
