# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.JournalLinesTest do
  @moduledoc """
  The engine writes a run's journal and each step's log as it goes
  (`MishkaAutomation.Engine.Lines`): the lines come in the order things happened, a retried step
  says its round, a step run keeps what it received with no secret, and a stopped run says so.
  """

  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Engine.{Journal, Lines}
  alias MishkaAutomation.RunEvent

  @url "http://93.184.215.14/hook"

  setup :set_req_test_to_shared

  setup :automation_site

  defp workflow!(ctx, steps) do
    paths =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Journal"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    workflow |> MishkaAutomation.publish_workflow!(opts(ctx)) |> at_level!(4)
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

  defp journal(ctx, run), do: MishkaAutomation.run_journal!(run.id, opts(ctx))

  test "a three-step run leaves its lines in order, each with a higher seq", ctx do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))
    workflow = workflow!(ctx, [http("a"), http("b"), http("c")])

    ref = watch_telemetry([Journal.written_event()])
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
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

    assert hd(lines).message =~
             "Run started by #{MishkaAutomation.People.display(ctx.admin.email)}, by hand"

    assert Enum.at(lines, 1).message =~ "Call a"
    assert Enum.all?(Enum.filter(lines, &(&1.kind == "step_done")), &(&1.meta["real"] == true))

    run_id = run.id

    assert_receive {[:mishka_cms, :automation_journal, :written], ^ref, %{count: 1},
                    %{run_id: ^run_id, kind: "run_finished"}}

    [first | _] = step_runs(run, opts(ctx))
    log = MishkaAutomation.step_log!(first.id, opts(ctx))
    assert Enum.map(log, & &1.kind) == ["step_started", "step_done"]
  end

  @tag :capture_log
  test "a retried step has two step runs, its second says round 2, and its error ends in one period",
       ctx do
    calls = :counters.new(1, [])

    stub_net(fn conn ->
      :counters.add(calls, 1, 1)

      case :counters.get(calls, 1) do
        1 -> Plug.Conn.send_resp(conn, 500, "no")
        _next -> Req.Test.json(conn, %{"ok" => true})
      end
    end)

    workflow =
      workflow!(ctx, [http("a", %{"retry" => %{"max_attempts" => 2, "backoff_seconds" => 1}})])

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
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

    assert [%{attempt: 1, state: :failed}, %{attempt: 2, state: :succeeded}] =
             step_runs(run, opts(ctx))

    kinds = ctx |> journal(run) |> Enum.map(&{&1.kind, &1.message})
    assert {"step_retried", retried} = Enum.find(kinds, &(elem(&1, 0) == "step_retried"))
    assert retried =~ "The server answered 500. Try 2 starts in"
    refute retried =~ ".."

    assert Enum.any?(kinds, fn {kind, message} ->
             kind == "step_started" and message =~ "try 2"
           end)

    assert {"run_finished", _message} = List.last(kinds)
  end

  test "a step run keeps what it received, with no secret", ctx do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))

    run =
      start_run!(
        %{
          workflow_id: workflow!(ctx, [http("a")]).id,
          input: %{"api_token" => "t0k", "lang" => "fa"}
        },
        opts(ctx)
      )

    drain()

    [%{input: input}] = step_runs(run, opts(ctx))
    assert %{"url" => @url, "method" => "POST"} = input["settings"]
    assert input["input"] == %{"api_token" => "[hidden]", "lang" => "fa"}
    refute inspect(input) =~ "t0k"

    assert Lines.received(%{"headers" => %{"Authorization" => "Bearer x", "X-Plain" => "shown"}}) ==
             %{"headers" => %{"Authorization" => "[hidden]", "X-Plain" => "shown"}}
  end

  test "a run a person stops says so in its journal, with the reason", ctx do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))
    run = start_run!(%{workflow_id: workflow!(ctx, [http("a")]).id}, opts(ctx))

    MishkaAutomation.cancel_run!(run, %{reason: "Moving the shop"}, opts(ctx))

    assert [%RunEvent{kind: "run_cancelled", message: message}] = journal(ctx, run)
    assert message =~ "Moving the shop"
  end

  test "a run whose job failed for good says so in its journal, once", ctx do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))
    run = start_run!(%{workflow_id: workflow!(ctx, [http("a")]).id}, opts(ctx))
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
