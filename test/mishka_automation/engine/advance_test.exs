# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.AdvanceTest do
  use MishkaAutomation.Test.Case, async: false

  import Ash.Signals.Test
  import Req.Test, only: [set_req_test_to_shared: 1]

  @workflow "admin:dashboard:automation:workflow"
  @url "http://93.184.215.14/hook"

  setup :set_req_test_to_shared

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    people =
      for role <- [:runner, :publisher, :viewer], into: %{} do
        user = create_user_with_permissions!([@workflow], site_id: site.id)

        MishkaAutomation.add_member!(%{project_id: project.id, user_id: user.id, role: role},
          actor: admin,
          tenant: site.id
        )

        {role, user}
      end

    %{people: people}
  end

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  # Each step sits in its own group, keyed by the step's id, so a path between two steps is a
  # pipe between their groups and compiles to exactly that edge.
  defp workflow!(ctx, steps, paths) do
    draft = %{
      "meta" => %{"name" => "Engine"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      create_workflow!(
        %{project_id: ctx.project.id, draft: draft},
        opts(ctx, ctx.admin)
      )

    workflow
    |> MishkaAutomation.publish_workflow!(opts(ctx, ctx.admin))
    |> at_level!(4)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.people.runner))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx, ctx.admin))
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx, ctx.admin))

  defp open_wait(ctx, run) do
    MishkaAutomation.list_waits!(opts(ctx, ctx.admin))
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  defp expire!(ctx, wait) do
    wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()
    drain()
  end

  defp http(id, retry \\ %{}),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => id,
      "settings" => %{"url" => @url, "method" => "POST"},
      "retry" => retry
    }

  defp approval(id),
    do: %{
      "id" => id,
      "type" => "approval",
      "name" => id,
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

  test "a run goes step by step, waits for a person, and finishes after the answer", ctx do
    calls = :counters.new(1, [])

    stub_net(fn conn ->
      :counters.add(calls, 1, 1)
      Req.Test.json(conn, %{"status" => "ok"})
    end)

    workflow =
      workflow!(ctx, [http("fetch"), approval("ask"), http("send")], [
        %{"from" => "fetch", "to" => "ask"},
        %{"from" => "ask", "to" => "send", "on" => "approved"}
      ])

    run = run!(ctx, workflow)
    assert run.state == :waiting
    assert run.asked
    assert run.current_step_id == "ask"
    assert run.data["steps"]["fetch"]["outcome"] == "ok"

    wait = open_wait(ctx, run)
    assert wait.kind == :decision
    assert wait.decision["prompt"] == "Send it?"

    assert {:error, _} =
             MishkaAutomation.answer_wait(
               wait,
               %{"answer" => "approved"},
               opts(ctx, ctx.people.viewer)
             )

    assert {:ok, _} =
             MishkaAutomation.answer_wait(
               wait,
               %{"answer" => "approved"},
               opts(ctx, ctx.people.publisher)
             )

    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.finished_at
    assert run.steps_done == 3

    assert Enum.map(step_runs(run, opts(ctx)), &{&1.step_id, &1.state}) ==
             [{"fetch", :succeeded}, {"ask", :waiting}, {"ask", :succeeded}, {"send", :succeeded}]

    assert :counters.get(calls, 1) == 2
  end

  test "a run whose place is a step its version does not hold fails with a sentence, never a raw error",
       ctx do
    stub_net(fn conn -> Req.Test.json(conn, %{"status" => "ok"}) end)

    workflow =
      workflow!(ctx, [http("fetch"), http("send")], [%{"from" => "fetch", "to" => "send"}])

    started = start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.people.runner))

    Ecto.Adapters.SQL.query!(
      Application.fetch_env!(:mishka_cms_core, :repo),
      "UPDATE mishka_automation_runs SET current_step_id = 'wait_batch' WHERE id = $1",
      [Ecto.UUID.dump!(started.id)]
    )

    drain()
    run = reload(ctx, started)
    assert run.state == :failed
    assert run.error == ~s{A step this run needs, "wait_batch", is missing from its version.}
  end

  test "each job, piece and wait is reported to telemetry", ctx do
    ref =
      watch_telemetry([
        [:mishka_cms, :automation_advance, :stop],
        [:mishka_cms, :automation_piece, :stop],
        [:mishka_cms, :automation_wait, :opened],
        [:mishka_cms, :automation_wait, :ended]
      ])

    delay = %{
      "id" => "wait",
      "type" => "delay",
      "name" => "wait",
      "settings" => %{"seconds" => 60}
    }

    run = run!(ctx, workflow!(ctx, [delay], []))
    run_id = run.id

    assert_received {[:mishka_cms, :automation_piece, :stop], ^ref, %{duration: _},
                     %{run_id: ^run_id, step_id: "wait", type: "delay", answer: :wait}}

    assert_received {[:mishka_cms, :automation_wait, :opened], ^ref, %{wait_ms: wait_ms},
                     %{run_id: ^run_id, kind: :timer, purpose: :step}}

    assert wait_ms > 50_000

    assert_received {[:mishka_cms, :automation_advance, :stop], ^ref, _,
                     %{run_id: ^run_id, state: :waiting}}

    expire!(ctx, open_wait(ctx, run))

    assert_received {[:mishka_cms, :automation_wait, :ended], ^ref, %{waited_ms: _},
                     %{run_id: ^run_id, state: :expired}}

    assert_received {[:mishka_cms, :automation_advance, :stop], ^ref, _,
                     %{run_id: ^run_id, state: :succeeded, steps_done: 1}}
  end

  @tag :capture_log
  test "a failed step is tried again after its backoff, then the run goes on", ctx do
    calls = :counters.new(1, [])

    stub_net(fn conn ->
      :counters.add(calls, 1, 1)
      status = if :counters.get(calls, 1) == 1, do: 503, else: 200
      Plug.Conn.send_resp(conn, status, "")
    end)

    workflow = workflow!(ctx, [http("send", %{"max_attempts" => 2, "backoff_seconds" => 1})], [])
    run = run!(ctx, workflow)

    assert run.state == :waiting
    wait = open_wait(ctx, run)
    assert wait.purpose == :retry

    expire!(ctx, wait)
    run = reload(ctx, run)
    assert run.state == :succeeded

    assert Enum.map(step_runs(run, opts(ctx)), &{&1.attempt, &1.state}) == [
             {1, :failed},
             {2, :succeeded}
           ]
  end

  @tag :capture_log
  test "a step that keeps failing follows its error edge, or fails the run", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 500, ""))

    handled =
      workflow!(ctx, [http("send", %{"max_attempts" => 1}), approval("ask")], [
        %{"from" => "send", "to" => "ask", "on" => "error"}
      ])

    run = run!(ctx, handled)
    assert run.state == :waiting
    assert run.data["steps"]["send"]["outcome"] == "error"

    unhandled = workflow!(ctx, [http("send", %{"max_attempts" => 1})], [])
    run = run!(ctx, unhandled)
    assert run.state == :failed
    assert run.error =~ "send"
  end

  test "a loop stops at its cap", ctx do
    stub_net(&Req.Test.json(&1, %{}))

    check = %{
      "id" => "check",
      "type" => "condition",
      "name" => "check",
      "settings" => %{
        "rules" => [%{"path" => "steps.fetch.output.status", "op" => "eq", "value" => "500"}]
      }
    }

    workflow =
      workflow!(ctx, [http("fetch"), check], [
        %{"from" => "fetch", "to" => "check"},
        %{
          "from" => "check",
          "to" => "fetch",
          "on" => "false",
          "max_visits" => 2,
          "at_cap" => "fail"
        }
      ])

    run = run!(ctx, workflow)
    assert run.state == :failed
    assert run.error =~ "limit"

    assert run.data["visits"]["fetch"] == 2,
           "a cap of 2 runs the group twice, the first run counted"
  end

  test "a group whose steps run together runs each of them, side by side, and the run goes on",
       ctx do
    calls = :counters.new(1, [])

    stub_net(fn conn ->
      :counters.add(calls, 1, 1)
      Req.Test.json(conn, %{})
    end)

    draft = %{
      "meta" => %{"name" => "Together"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "share", "name" => "Share", "mode" => "together"}],
      "steps" => [
        Map.put(http("blog"), "group", "share"),
        Map.put(http("chat"), "group", "share")
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.people.runner))

    for _round <- 1..3,
        queue <- queues(),
        do: Oban.drain_queue(queue: queue, with_recursion: true)

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["share__join"]["output"]["ok"] == 2
    assert :counters.get(calls, 1) == 2
  end

  test "a delay waits, and its timer moves the run on", ctx do
    delay = %{
      "id" => "wait",
      "type" => "delay",
      "name" => "wait",
      "settings" => %{"seconds" => 60}
    }

    workflow = workflow!(ctx, [delay], [])

    run = run!(ctx, workflow)
    assert run.state == :waiting
    wait = open_wait(ctx, run)
    assert wait.kind == :timer
    assert DateTime.compare(wait.until, DateTime.utc_now()) == :gt

    expire!(ctx, wait)
    assert reload(ctx, run).state == :succeeded
  end

  test "a job run again after its progress was lost runs no step twice", ctx do
    calls = :counters.new(1, [])

    stub_net(fn conn ->
      :counters.add(calls, 1, 1)
      Req.Test.json(conn, %{})
    end)

    workflow =
      workflow!(ctx, [http("one"), http("two"), http("three")], [
        %{"from" => "one", "to" => "two"},
        %{"from" => "two", "to" => "three"}
      ])

    run = run!(ctx, workflow)
    assert run.state == :succeeded
    assert :counters.get(calls, 1) == 3

    lost =
      run
      |> going!()
      |> Ash.Changeset.for_update(
        :progress,
        %{data: %{}, current_step_id: nil, steps_done: 0},
        engine(ctx)
      )
      |> Ash.update!()

    lost
    |> Ash.Changeset.for_update(:advance, %{}, engine(ctx))
    |> Ash.update!()

    assert reload(ctx, run).state == :succeeded
    assert :counters.get(calls, 1) == 3
  end

  test "cancelling a waiting run closes its wait, so nothing wakes it", ctx do
    delay = %{
      "id" => "wait",
      "type" => "delay",
      "name" => "wait",
      "settings" => %{"seconds" => 60}
    }

    run = run!(ctx, workflow!(ctx, [delay], []))
    wait = open_wait(ctx, run)

    run_id = run.id

    assert {:ok, %{state: :cancelled}} =
             assert_emits_signal(
               MishkaAutomation.Engine.Signals,
               :run_cancelled,
               %{run_id: ^run_id},
               fn ->
                 MishkaAutomation.cancel_run(run, opts(ctx, ctx.people.publisher))
               end
             )

    assert open_wait(ctx, run) == nil

    closed = Enum.find(MishkaAutomation.list_waits!(opts(ctx, ctx.admin)), &(&1.id == wait.id))
    assert closed.state == :cancelled

    assert {:error, error} =
             closed |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update()

    assert Exception.message(error) =~ "open"

    # A stale copy's time coming finds the run stopped: it stays closed and wakes nothing.
    assert {:ok, %{state: :cancelled}} =
             wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update()

    assert reload(ctx, run).state == :cancelled
  end

  test "an answer is a wait_ended signal the run wakes on, and nobody wakes a run by hand", ctx do
    workflow = workflow!(ctx, [approval("ask")], [])
    run = run!(ctx, workflow)
    wait = open_wait(ctx, run)
    run_id = run.id

    assert_emits_signal(
      MishkaAutomation.Engine.Signals,
      :wait_ended,
      %{run_id: ^run_id, step_id: "ask", payload: %{"answer" => "approved"}},
      fn ->
        MishkaAutomation.answer_wait!(
          wait,
          %{"answer" => "approved"},
          opts(ctx, ctx.people.publisher)
        )
      end
    )

    assert reload(ctx, run).state == :running

    assert {:error, %Ash.Error.Forbidden{}} =
             run
             |> Ash.Changeset.for_update(:wake, %{step_id: "ask", visit: 1}, opts(ctx, ctx.admin))
             |> Ash.update()
  end

  test "nobody but the engine moves a run", ctx do
    stub_net(&Req.Test.json(&1, %{}))
    run = run!(ctx, workflow!(ctx, [http("fetch")], []))

    assert {:error, %Ash.Error.Forbidden{}} =
             run
             |> Ash.Changeset.for_update(:progress, %{steps_done: 9}, opts(ctx, ctx.admin))
             |> Ash.update()
  end
end
