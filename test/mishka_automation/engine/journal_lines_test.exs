# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.JournalLinesTest do
  @moduledoc """
  The engine writes a run's journal and each step's log as it goes
  (`MishkaAutomation.Engine.Lines`): the lines come in the order things happened, a retried step
  says its round, a step run keeps what it received with no secret, and a stopped run says so.
  """

  use MishkaAutomation.DataCase, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Engine.{Journal, Lines}
  alias MishkaAutomation.RunEvent
  alias MishkaAutomation.StepTypes.Net

  @url "http://93.184.215.14/hook"

  setup :set_req_test_to_shared

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp workflow!(ctx, steps) do
    paths =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Journal"},
      "trigger" => %{"type" => "manual"},
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      MishkaAutomation.create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    MishkaAutomation.publish_workflow!(workflow, opts(ctx))
  end

  defp http(id, extra \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "type" => "http",
          "name" => "Call " <> id,
          "settings" => %{"url" => @url, "method" => "POST"}
        },
        extra
      )

  defp drain, do: Oban.drain_queue(queue: :automation, with_recursion: true)

  defp journal(ctx, run), do: MishkaAutomation.run_journal!(run.id, opts(ctx))

  defp step_runs(ctx, run) do
    MishkaAutomation.list_step_runs!(opts(ctx))
    |> Enum.filter(&(&1.run_id == run.id))
    |> Enum.sort_by(& &1.inserted_at, DateTime)
  end

  test "a three-step run leaves its lines in order, each with a higher seq", ctx do
    Req.Test.stub(Net, &Req.Test.json(&1, %{"ok" => true}))
    workflow = workflow!(ctx, [http("a"), http("b"), http("c")])

    ref = :telemetry_test.attach_event_handlers(self(), [Journal.written_event()])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    lines = journal(ctx, run)

    assert Enum.map(lines, & &1.kind) == [
             "run_started",
             "step_started",
             "step_done",
             "step_started",
             "step_done",
             "step_started",
             "step_done",
             "run_finished"
           ]

    seqs = Enum.map(lines, & &1.seq)
    assert seqs == Enum.sort(seqs) and length(Enum.uniq(seqs)) == length(seqs)
    assert hd(lines).message =~ "Run started by #{ctx.admin.email}, by hand"
    assert Enum.at(lines, 1).message =~ "Call a"
    assert Enum.all?(Enum.filter(lines, &(&1.kind == "step_done")), &(&1.meta["real"] == true))

    run_id = run.id

    assert_receive {[:mishka_cms, :automation_journal, :written], ^ref, %{count: 1},
                    %{run_id: ^run_id, kind: "run_finished"}}

    [first | _] = step_runs(ctx, run)
    log = MishkaAutomation.step_log!(first.id, opts(ctx))
    assert Enum.map(log, & &1.kind) == ["step_started", "step_done"]
  end

  test "a retried step has two step runs and its second says round 2", ctx do
    calls = :counters.new(1, [])

    Req.Test.stub(Net, fn conn ->
      :counters.add(calls, 1, 1)

      case :counters.get(calls, 1) do
        1 -> Plug.Conn.send_resp(conn, 500, "no")
        _next -> Req.Test.json(conn, %{"ok" => true})
      end
    end)

    workflow =
      workflow!(ctx, [http("a", %{"retry" => %{"max_attempts" => 2, "backoff_seconds" => 1}})])

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    [wait] = Enum.filter(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))

    wait
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()

    assert [%{attempt: 1, state: :failed}, %{attempt: 2, state: :succeeded}] = step_runs(ctx, run)

    kinds = ctx |> journal(run) |> Enum.map(&{&1.kind, &1.message})
    assert {"step_retried", retried} = Enum.find(kinds, &(elem(&1, 0) == "step_retried"))
    assert retried =~ "Round 2"

    assert Enum.any?(kinds, fn {kind, message} ->
             kind == "step_started" and message =~ "round 2"
           end)

    assert {"run_finished", _message} = List.last(kinds)
  end

  test "a step run keeps what it received, with no secret", ctx do
    Req.Test.stub(Net, &Req.Test.json(&1, %{"ok" => true}))

    run =
      MishkaAutomation.start_run!(
        %{
          workflow_id: workflow!(ctx, [http("a")]).id,
          input: %{"api_token" => "t0k", "lang" => "fa"}
        },
        opts(ctx)
      )

    drain()

    [%{input: input}] = step_runs(ctx, run)
    assert %{"url" => @url, "method" => "POST"} = input["settings"]
    assert input["input"] == %{"api_token" => "[hidden]", "lang" => "fa"}
    refute inspect(input) =~ "t0k"

    assert Lines.received(%{"headers" => %{"Authorization" => "Bearer x", "X-Plain" => "shown"}}) ==
             %{"headers" => %{"Authorization" => "[hidden]", "X-Plain" => "shown"}}
  end

  test "a run a person stops says so in its journal, with the reason", ctx do
    Req.Test.stub(Net, &Req.Test.json(&1, %{"ok" => true}))
    run = MishkaAutomation.start_run!(%{workflow_id: workflow!(ctx, [http("a")]).id}, opts(ctx))

    MishkaAutomation.cancel_run!(run, %{reason: "Moving the shop"}, opts(ctx))

    assert [%RunEvent{kind: "run_cancelled", message: message}] = journal(ctx, run)
    assert message =~ "Moving the shop"
  end

  test "a run whose job failed for good says so in its journal, once", ctx do
    Req.Test.stub(Net, &Req.Test.json(&1, %{"ok" => true}))
    run = MishkaAutomation.start_run!(%{workflow_id: workflow!(ctx, [http("a")]).id}, opts(ctx))
    engine = [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

    failed =
      run
      |> Ash.Changeset.for_update(:fail, %{error: "The database went away."}, engine)
      |> Ash.update!()

    assert failed.state == :failed
    assert [%RunEvent{kind: "run_failed", message: message}] = journal(ctx, run)
    assert message =~ "The database went away"

    failed
    |> Ash.Changeset.for_update(:fail, %{error: "Again."}, engine)
    |> Ash.update!()

    assert [%RunEvent{kind: "run_failed"}] = journal(ctx, run)
  end
end
