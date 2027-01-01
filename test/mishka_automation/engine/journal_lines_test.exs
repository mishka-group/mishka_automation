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

  import ExUnit.CaptureLog, only: [capture_log: 1]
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

  defp log(id),
    do: %{
      "id" => id,
      "type" => "flow.log",
      "name" => "Note " <> id,
      "settings" => %{"message" => "Line of " <> id}
    }

  defp journal(ctx, run), do: MishkaAutomation.run_journal!(run.id, opts(ctx))

  # The run's own writes and reads in this process while its job runs.
  defp run_queries(ctx, steps) do
    run = start_run!(%{workflow_id: workflow!(ctx, steps).id}, opts(ctx))
    {_drained, sources} = queries(fn -> drain() end)
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    Enum.count(sources, &(&1 == "mishka_automation_runs"))
  end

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

    # What the failed call was answered stands in the run's own log, never in the server's.
    refute capture_log(&drain/0) =~ "The server answered 500"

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
          input: %{"api_token" => "t0k", "lang" => "ar"}
        },
        opts(ctx)
      )

    drain()

    [%{input: input}] = step_runs(run, opts(ctx))
    assert %{"url" => @url, "method" => "POST"} = input["settings"]
    assert input["input"] == %{"api_token" => "[hidden]", "lang" => "ar"}
    refute inspect(input) =~ "t0k"

    assert Lines.received(%{"headers" => %{"Authorization" => "Bearer x", "X-Plain" => "shown"}}) ==
             %{"headers" => %{"Authorization" => "[hidden]", "X-Plain" => "shown"}}
  end

  test "a number of tokens is shown, a token never is" do
    counts = %{
      "settings" => %{"max_tokens" => 300, "judge_max_tokens" => 200},
      "usage" => %{"tokens_in" => 12, tokens_out: 5}
    }

    assert Lines.received(counts) == counts

    # a count nobody filled in hides nothing
    empty = %{"max_tokens" => nil, "judge_max_tokens" => ""}
    assert Lines.received(empty) == empty

    # a text under a count's name may be anything, and a number under another name a PIN or a key
    for secret <- [
          %{"max_tokens" => "sk-live-1"},
          %{"tokens_in" => ["sk-live-1"]},
          %{"tokens" => %{"a" => "sk-live-1"}},
          %{"token" => 123_456},
          %{"access_token" => 123_456},
          %{"tokens_in_key" => 123_456},
          %{"api_key" => "sk-live-1"},
          %{"password" => 1234}
        ] do
      [{name, _value}] = Map.to_list(secret)
      assert Lines.received(secret) == %{name => "[hidden]"}
      assert Lines.received([%{"deep" => secret}]) == [%{"deep" => %{name => "[hidden]"}}]
    end
  end

  test "a passage is shown, and every name of a password is hidden" do
    shown = %{"passage" => "Refunds take 14 days.", "passages" => ["One."], "passed" => 3}
    assert Lines.received(shown) == shown

    for name <- ~w(pass user_pass smtpPass passwd passcode passphrase password passage_token) do
      assert Lines.received(%{name => "s3cret"}) == %{name => "[hidden]"}
    end
  end

  test "a text hides the value after a secret's name, and keeps its words and its counts" do
    for {text, shown} <- [
          {"sent with token=abc, twice", "sent with token=[hidden], twice"},
          {"api_key: sk-live-1", "api_key: [hidden]"},
          {"Authorization: Bearer abc", "Authorization: [hidden]"},
          {~s(%{"client_secret" => "a b", lang: "ar"}),
           ~s(%{"client_secret" => [hidden], lang: "ar"})},
          {~s({"ok":true,"token":"abc"}), ~s({"ok":true,"token":"[hidden]"})},
          {~s({"token":"abc","title":"cut sho), ~s({"token":[hidden],"title":"cut sho)}
        ],
        do: assert(Lines.received_text(text) == shown)

    for text <- [
          "Checks passed: 3",
          "max_tokens: 300, tokens_in=12",
          "Read 12 tokens in 2 calls",
          ~s({ "title" : "Hello" }),
          "42"
        ],
        do: assert(Lines.received_text(text) == text)
  end

  test "a text that is one very long word is read once, not once from each of its letters" do
    text = String.duplicate("b", 200_000)
    assert Lines.received_text(text) == text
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

    assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
             failed
             |> Ash.Changeset.for_update(:fail, %{error: "Again."}, engine)
             |> Ash.update()

    assert [%RunEvent{kind: "run_failed"}] = journal(ctx, run)
  end

  test "a step's log lines and its done line are one insert, each counted, each kept once", ctx do
    run = start_run!(%{workflow_id: workflow!(ctx, [log("a")]).id}, opts(ctx))
    drain()
    [step_run] = step_runs(run, opts(ctx))
    step = log("a")

    assert step_run.id |> MishkaAutomation.step_log!(opts(ctx)) |> Enum.map(& &1.kind) ==
             ["step_started", "log_info", "step_done"]

    ref = watch_telemetry([Journal.written_event()])

    {:ok, written} =
      Journal.write_many(run, [
        {"log_info", [message: "x", step_run: step_run, key: "extra:1"]},
        {"log_info", [message: "y", step_run: step_run, key: "extra:2"]}
      ])

    assert Enum.map(written, & &1.message) == ["x", "y"]
    assert_received {_event, ^ref, %{count: 1}, %{kind: "log_info"}}
    assert_received {_event, ^ref, %{count: 1}, %{kind: "log_info"}}

    {_ok, sources} =
      queries(fn ->
        Lines.step_done(run, step, step_run, "ok", false, 1, nil, [%{message: "Line of a"}])
      end)

    assert sources == ["mishka_automation_run_events"]
    refute_received {_event, ^ref, _measurements, _metadata}

    assert {:ok, []} =
             Journal.write_many(run, [{"log_info", [message: "x", key: "extra:1"]}])

    refute_received {_event, ^ref, _measurements, _metadata}
  end

  test "a chain of steps harmless to repeat writes the run no more often than one such step",
       ctx do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))
    one = run_queries(ctx, [log("a")])
    three = run_queries(ctx, [log("a"), log("b"), log("c")])
    around_a_call = run_queries(ctx, [log("a"), http("b"), log("c")])

    assert three == one
    # at least once into the call and once out of it
    assert around_a_call >= one + 2
  end

  @tag :capture_log
  test "a job killed after two harmless steps runs them again from its start, writing each once",
       ctx do
    run = start_run!(%{workflow_id: workflow!(ctx, [log("a"), log("b"), log("c")]).id}, opts(ctx))
    handler = "killed-after-b-#{inspect(self())}"
    test = self()

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms, :automation_piece, :stop],
        fn _event, _measurements, %{step_id: step_id}, test ->
          if step_id == "b" and self() != test, do: Process.exit(self(), :kill)
        end,
        test
      )

    {:ok, job} =
      Task.Supervisor.start_child(MishkaAutomation.Engine.Steps, fn ->
        MishkaAutomation.Engine.Advance.run(run, ctx.admin)
      end)

    watched = Process.monitor(job)
    assert_receive {:DOWN, ^watched, :process, ^job, :killed}
    :telemetry.detach(handler)

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).current_step_id in [nil, "a"]

    drain()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    step_runs = step_runs(run, opts(ctx))
    assert step_runs |> Enum.map(& &1.step_id) |> Enum.sort() == ["a", "b", "c"]
    assert Enum.all?(step_runs, &(&1.state == :succeeded))

    kinds = ctx |> journal(run) |> Enum.map(& &1.kind)
    assert Enum.count(kinds, &(&1 == "run_started")) == 1
    assert Enum.count(kinds, &(&1 == "run_finished")) == 1

    for step_run <- step_runs do
      log = step_run.id |> MishkaAutomation.step_log!(opts(ctx)) |> Enum.map(& &1.kind)
      assert log == ["step_started", "log_info", "step_done"], step_run.step_id
    end
  end
end
