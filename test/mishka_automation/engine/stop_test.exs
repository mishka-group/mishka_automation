# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StopTest do
  @moduledoc """
  A run stopped while one of its steps works stays stopped (#319), however that work ends: what it
  brings back is kept on the step's record and starts nothing. A step here works until the test
  ends it (`MishkaAutomation.Test.AtWork`), so each order of events is the test's own.
  """
  # The test step types are plugged into the node's `automation:steps` event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Branch, Effect, Repo, Run, RunEvent, SpendHold, Wait}
  alias MishkaAutomation.Engine.Walk
  alias MishkaAutomation.Resources.Actions.EndWork
  alias MishkaAutomation.Test.AtWork
  alias MishkaCmsCore.Notify.Notification

  @ok {:ok, %{outcome: "ok", output: %{"n" => 1}}}

  setup do
    AtWork.listen()
    plug_in(:step_types, MishkaAutomation.Test.Hooks.AtWorkSteps)
  end

  setup :automation_site

  defp at_work(id, extra \\ %{}),
    do: Map.merge(%{"id" => id, "type" => "test.at_work", "name" => id, "group" => "main"}, extra)

  defp main, do: [%{"key" => "main", "name" => "Main"}]

  defp workflow!(ctx, steps, groups \\ nil, pipes \\ []) do
    draft = %{
      "meta" => %{"name" => "Stop"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups || main(),
      "steps" => steps,
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp start!(ctx, workflow, input \\ %{}),
    do: start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))

  # The queues run in a process of their own, so the test acts while a step works.
  defp jobs, do: Task.async(fn -> drain() end)

  defp stop!(ctx, run),
    do: run |> reload(ctx) |> MishkaAutomation.cancel_run!(%{reason: "Not now"}, opts(ctx))

  defp reload(run, ctx), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp of_run(resource, ctx, run),
    do: resource |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))

  # Whatever the clock still holds for the run (a next try, a card's end) comes at once.
  defp stays_stopped(ctx, run, stopped, before \\ []) do
    drain(scheduled: true)

    after_all = reload(run, ctx)
    assert after_all.state == :cancelled
    assert after_all.error == "Not now"
    assert after_all.finished_at == stopped.finished_at
    assert after_all.data == stopped.data
    assert after_all.steps_done == stopped.steps_done

    refute_received {:at_work, _step, _pid}
    assert run |> step_runs(opts(ctx)) |> Enum.filter(&(&1.state == :running)) == []
    assert Wait |> of_run(ctx, run) |> Enum.filter(&(&1.state == :open)) == []

    assert Branch |> of_run(ctx, run) |> Enum.all?(&(&1.state in [:succeeded, :failed, :skipped]))

    kinds = RunEvent |> of_run(ctx, run) |> Enum.map(& &1.kind)
    assert Enum.count(kinds, &(&1 == "run_cancelled")) == 1
    assert Enum.filter(kinds, &(&1 in ~w(run_failed run_finished step_retried))) == before

    assert Notification
           |> Ash.Query.filter(type == "automation:run:failed")
           |> Ash.read!(authorize?: false, tenant: ctx.site.id) == []
  end

  @endings [
    {"answers well", @ok, %{}},
    {"fails", {:error, "It broke."}, %{}},
    {"fails for good", {:error, %{message: "Never.", retryable: false}}, %{}},
    {"crashes", :crash, %{}},
    {"asks to be called again", {:ok, %{continue: %{"at" => 1}}}, %{}},
    {"asks to wait for a time", {:ok, %{wait: %{until: ~U[2020-01-01 00:00:00.000000Z]}}}, %{}},
    {"reaches its time limit", :never, %{"timeout_seconds" => 1}}
  ]

  for type <- ["test.at_work", "test.at_work_plain"], {how, answer, extra} <- @endings do
    @tag :capture_log
    test "a run stopped while its #{type} step works stays stopped when the step then #{how}",
         ctx do
      first = at_work("first", Map.put(unquote(Macro.escape(extra)), "type", unquote(type)))
      run = start!(ctx, workflow!(ctx, [first, at_work("next")]))
      jobs = jobs()
      assert_receive {:at_work, "first", working}

      stopped = stop!(ctx, run)
      AtWork.finish(working, unquote(Macro.escape(answer)))
      Task.await(jobs)

      stays_stopped(ctx, run, stopped)
    end
  end

  test "what the step brings back is kept on its record and told in its log, and nothing else",
       ctx do
    run = start!(ctx, workflow!(ctx, [at_work("first"), at_work("next")]))
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    stop!(ctx, run)

    # the moment it is stopped the record says so, whatever the step still does
    assert [%{state: :cancelled, finished_at: %DateTime{} = at, output: nil}] =
             step_runs(run, opts(ctx))

    AtWork.finish(working, @ok)
    Task.await(jobs)

    assert [%{state: :cancelled, finished_at: ^at, outcome: "ok", output: %{"n" => 1}} = kept] =
             step_runs(run, opts(ctx))

    assert ["step_started", "step_late"] =
             kept.id |> MishkaAutomation.step_log!(opts(ctx)) |> Enum.map(& &1.kind)
  end

  @tag :capture_log
  test "a step that waits for its next try is not tried again", ctx do
    first = at_work("first", %{"retry" => %{"max_attempts" => 3, "backoff_seconds" => 60}})
    run = start!(ctx, workflow!(ctx, [first, at_work("next")]))
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    AtWork.finish(working, {:error, "It broke."})
    Task.await(jobs)
    assert [%{state: :failed}] = step_runs(run, opts(ctx))

    stays_stopped(ctx, run, stop!(ctx, run), ["step_retried"])
  end

  test "an effect a stopped step answers is never written nor delivered", ctx do
    run = start!(ctx, workflow!(ctx, [at_work("tell", %{"type" => "test.at_work_ours"})]))
    jobs = jobs()
    assert_receive {:at_work, "tell", working}
    stopped = stop!(ctx, run)

    AtWork.finish(
      working,
      {:ok, %{outcome: "ok", output: %{}, effects: [%{payload: %{"to" => "ann"}}]}}
    )

    Task.await(jobs)
    stays_stopped(ctx, run, stopped)

    assert Effect
           |> Ash.Query.filter(run_id == ^run.id)
           |> Ash.read!(authorize?: false, tenant: ctx.site.id) == []

    refute_received {:delivered, _payload}
  end

  @tag :capture_log
  test "a step a loop runs again, stopped in its second round, is the last of it", ctx do
    again = [
      %{
        "from" => "main",
        "to" => "main",
        "kind" => "loop",
        "max_visits" => 3,
        "condition" => %{
          "value" => "steps.first.outcome",
          "is" => "eq",
          "compared_with" => "ok"
        }
      }
    ]

    run = start!(ctx, workflow!(ctx, [at_work("first")], main(), again))
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    AtWork.finish(working, @ok)
    assert_receive {:at_work, "first", working}

    stopped = stop!(ctx, run)
    AtWork.finish(working, @ok)
    Task.await(jobs)

    stays_stopped(ctx, run, stopped)

    assert [%{visit: 1, state: :succeeded}, %{visit: 2, state: :cancelled}] =
             run |> step_runs(opts(ctx)) |> Enum.filter(&(&1.step_id == "first"))
  end

  describe "a step inside a group" do
    @groups %{
      "for each, a branch an item" =>
        {"for_each", %{"items" => "input.items", "lane" => "item", "max_parallel" => 2}},
      "together" => {"together", %{}}
    }

    for {name, {mode, rules}} <- @groups,
        answer <- [:ok, :error, :crash],
        first <- [:step, :gate] do
      @tag :capture_log
      test "#{name}: it ends with #{answer} after the stop, the #{first} first", ctx do
        group = %{
          "key" => "main",
          "name" => "Main",
          "mode" => unquote(mode),
          "rules" => unquote(Macro.escape(rules))
        }

        steps =
          case unquote(mode) do
            "for_each" -> [at_work("each")]
            _together -> [at_work("one"), at_work("two")]
          end

        steps = steps ++ [at_work("after", %{"group" => "after"})]
        groups = [group, %{"key" => "after", "name" => "After"}]

        run =
          start!(ctx, workflow!(ctx, steps, groups, [%{"from" => "main", "to" => "after"}]), %{
            "items" => [1, 2, 3]
          })

        jobs = jobs()
        assert_receive {:at_work, _step, working}
        stopped = stop!(ctx, run)

        # the gate's own close is a job: it comes before the step's answer, or after it
        if unquote(first) == :gate, do: Oban.drain_queue(queue: :automation)

        AtWork.finish(
          working,
          %{ok: @ok, error: {:error, "It broke."}, crash: :crash}[unquote(answer)]
        )

        Task.await(jobs)
        stays_stopped(ctx, run, stopped)

        # stopped at work, never "skipped"
        cut = run |> step_runs(opts(ctx)) |> Enum.filter(&(&1.type == "test.at_work"))
        assert cut != []
        assert Enum.all?(cut, &(&1.state == :cancelled))
        assert Ash.load!(reload(run, ctx), :cut_at_work, opts(ctx)).cut_at_work
      end
    end

    test "a for-each's chunk ends where it is", ctx do
      group = %{
        "key" => "main",
        "name" => "Main",
        "mode" => "for_each",
        "rules" => %{"items" => "input.items"}
      }

      once = %{"type" => "test.at_work_chunked", "retry" => %{"max_attempts" => 1}}
      steps = [at_work("one", once), at_work("two", once)]
      run = start!(ctx, workflow!(ctx, steps, [group]), %{"items" => [1]})
      jobs = jobs()
      assert_receive {:at_work, "one", working}
      assert [%{chunk: true}] = of_run(Branch, ctx, run)

      stopped = stop!(ctx, run)
      AtWork.finish(working, @ok)
      Task.await(jobs)
      stays_stopped(ctx, run, stopped)
    end
  end

  test "a step recorded in the same moment as the stop is stopped with the run's work", ctx do
    run = start!(ctx, workflow!(ctx, [at_work("first")]))
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    stop!(ctx, run)

    # what a record written before the stop's commit and seen after it looks like
    Repo.query!(
      "UPDATE mishka_automation_step_runs SET state = 'running', finished_at = NULL WHERE run_id = $1",
      [Ecto.UUID.dump!(run.id)]
    )

    Oban.drain_queue(queue: :automation)
    assert [%{state: :cancelled, finished_at: %DateTime{}}] = step_runs(run, opts(ctx))

    AtWork.finish(working, @ok)
    Task.await(jobs)
  end

  test "the run a step started is stopped with it, while a step of that run works", ctx do
    child = workflow!(ctx, [at_work("inner"), at_work("next")])

    sub = %{
      "type" => "flow.subflow",
      "settings" => %{"workflow_id" => child.id, "input" => %{}}
    }

    run = start!(ctx, workflow!(ctx, [at_work("sub", sub), at_work("after")]))
    jobs = jobs()
    assert_receive {:at_work, "inner", working}
    [started] = Run |> Ash.Query.filter(parent_run_id == ^run.id) |> Ash.read!(opts(ctx))

    stopped = stop!(ctx, run)
    Oban.drain_queue(queue: :automation, with_recursion: true)
    assert %{state: :cancelled} = ended = reload(started, ctx)

    AtWork.finish(working, @ok)
    Task.await(jobs)

    stays_stopped(ctx, run, stopped)
    assert %{state: :cancelled, finished_at: at} = reload(started, ctx)
    assert at == ended.finished_at
    assert [%{state: :cancelled, step_id: "inner"}] = step_runs(started, opts(ctx))
  end

  test "Stop on many runs at once stops each, whatever its step then brings back", ctx do
    workflow = workflow!(ctx, [at_work("first"), at_work("next")])
    runs = for _n <- 1..3, do: start!(ctx, workflow)

    # a job each: `:advance` runs in the process that asks
    working =
      for run <- runs do
        job = Task.async(fn -> MishkaAutomation.Engine.Advance.run(run, ctx.admin) end)
        assert_receive {:at_work, "first", pid}
        {pid, job}
      end

    ids = Enum.map(runs, & &1.id)

    assert %Ash.BulkResult{status: :success} =
             Run
             |> Ash.Query.filter(id in ^ids)
             |> Ash.bulk_update(:cancel, %{reason: "Not now"},
               actor: ctx.admin,
               tenant: ctx.site.id,
               strategy: :stream,
               notify?: true,
               return_errors?: true
             )

    stopped = Enum.map(runs, &reload(&1, ctx))

    for {{pid, job}, answer} <- Enum.zip(working, [@ok, {:error, "It broke."}, @ok]) do
      AtWork.finish(pid, answer)
      assert %{state: :cancelled} = Task.await(job)
    end

    for {run, stopped} <- Enum.zip(runs, stopped), do: stays_stopped(ctx, run, stopped)
  end

  describe "a node that goes down" do
    # Oban's Lifeline makes a job whose node is gone available again.
    defp rescued,
      do: Repo.query!("UPDATE oban_jobs SET state = 'available' WHERE state = 'executing'")

    for order <- [:before, :after] do
      test "#{order} the stop: the rescued job runs nothing", ctx do
        Process.flag(:trap_exit, true)
        run = start!(ctx, workflow!(ctx, [at_work("first"), at_work("next")]))
        jobs = jobs()
        assert_receive {:at_work, "first", working}
        step = Process.monitor(working)

        stopped =
          case unquote(order) do
            :before ->
              Task.shutdown(jobs, :brutal_kill)
              stop!(ctx, run)

            :after ->
              stopped = stop!(ctx, run)
              Task.shutdown(jobs, :brutal_kill)
              stopped
          end

        # the step's own process goes with its job
        assert_receive {:DOWN, ^step, :process, ^working, _reason}
        rescued()
        stays_stopped(ctx, run, stopped)
      end
    end

    test "its unfinished piece is finished without running, and its records are deleted", ctx do
      Process.flag(:trap_exit, true)
      run = start!(ctx, workflow!(ctx, [at_work("first")]))
      jobs = jobs()
      assert_receive {:at_work, "first", _working}
      Task.shutdown(jobs, :brutal_kill)
      stop!(ctx, run)
      rescued()

      AshOban.Test.schedule_and_run_triggers({Run, :forget_pieces}, with_recursion: true)
      assert %{pieces_forgotten_at: %DateTime{}} = reload(run, ctx)
      refute_received {:at_work, _step, _pid}
    end
  end

  test "what the run's model calls held of a budget is given back once it is stopped", ctx do
    run = start!(ctx, workflow!(ctx, [at_work("ask")]))
    jobs = jobs()
    assert_receive {:at_work, "ask", working}

    held = fn -> SpendHold |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length() end

    for id <- [run.id, Ash.UUID.generate()] do
      SpendHold
      |> Ash.Changeset.for_create(
        :hold,
        %{amount: 1, run_id: id, until: DateTime.add(DateTime.utc_now(), 600)},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()
    end

    ref = watch_telemetry([EndWork.ended_event()])
    stop!(ctx, run)
    assert held.() == 2
    Oban.drain_queue(queue: :automation)
    run_id = run.id
    assert_received {_event, ^ref, %{jobs: 1}, %{run_id: ^run_id}}
    assert held.() == 1

    AtWork.finish(working, @ok)
    Task.await(jobs)
  end

  test "a stop that comes after the end says so, and changes nothing", ctx do
    run = start!(ctx, workflow!(ctx, [at_work("first")]))
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    before = reload(run, ctx)
    AtWork.finish(working, @ok)
    Task.await(jobs)

    assert {:error, error} = MishkaAutomation.cancel_run(before, opts(ctx))
    assert Exception.message(error) =~ "had already ended"
    assert %{state: :succeeded, error: nil} = reload(run, ctx)
  end

  test "a step's own writes cost what they did: one query each, the stop asked inside", ctx do
    run = start!(ctx, workflow!(ctx, [at_work("first")]))
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    [step_run] = step_runs(run, opts(ctx))

    state = %{
      run: run,
      steps: %{"first" => at_work("first")},
      opts: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}]
    }

    assert {{:ok, _settled}, ["mishka_automation_step_runs"]} =
             queries(fn -> Walk.settle(state, step_run, %{state: :succeeded, outcome: "ok"}) end)

    AtWork.finish(working, @ok)
    Task.await(jobs)
  end

  test "a wait is opened under a share lock on its run, in the write's own transaction", ctx do
    run = start!(ctx, workflow!(ctx, [at_work("first")]))
    ref = watch_telemetry([[:mishka_automation, :repo, :query]])

    Wait
    |> Ash.Changeset.for_create(
      :open,
      %{run_id: run.id, step_id: "first", visit: 1, kind: :timer, key: "#{run.id}:first:1"},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.create!()

    asked =
      ref
      |> statements()
      |> Enum.drop_while(&(&1 != "begin"))
      |> Enum.find(&(&1 =~ ~s(FROM "mishka_automation_runs")))

    assert asked =~ "FOR SHARE"
  end

  defp statements(ref) do
    receive do
      {_event, ^ref, _measured, %{query: query}} -> [query | statements(ref)]
    after
      0 -> []
    end
  end
end
