# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.RestartTest do
  @moduledoc """
  A deploy (`MishkaAutomation.Engine.Restart`): the queues are told to stop while a step calls an outside
  service. A call that ends in the grace is the last one there, and the next step begins on the server that
  starts. A call that does not is cut inside the grace, and the run goes on at once, with no look of Oban's
  Lifeline and no scheduler. Run with `--repeat-until-failure 50`.
  """
  use MishkaAutomation.Test.RealQueues, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Engine.{Door, Restart}
  alias MishkaAutomation.{RunEvent, StepRun, Topics}
  alias MishkaAutomation.Test.{Evals, ProbeEvals}

  @moduletag :capture_log
  # Every job still at work is cut as soon as it sees the stop.
  @short [shutdown_grace_period: 2_000]

  defmodule Thinks do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.thinks",
      label: "Thinks",
      summary: "Asks as a model is asked, in the call lane.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      lane: :call,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, _context) do
      send(:persistent_term.get(__MODULE__), {:thinks, self()})
      receive(do: (:answer -> {:ok, %{outcome: "ok", output: %{}}}))
    end
  end

  defmodule Steps do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Engine.RestartTest.Thinks]}}
  end

  setup :set_req_test_to_shared

  # Each call says so and waits for its answer.
  setup do
    test = self()

    stub_net(fn conn ->
      [step] = conn.path_info
      send(test, {:called, step, Plug.Conn.get_req_header(conn, "idempotency-key"), self()})
      receive(do: (:answer -> Req.Test.json(conn, %{"done" => step})))
    end)

    :ok
  end

  defp call(id, receiver \\ "honours"),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => id,
      "settings" => %{
        "url" => "http://93.184.215.14/#{id}",
        "method" => "POST",
        "receiver" => receiver
      },
      "retry" => %{"max_attempts" => 1}
    }

  defp start!(ctx, steps, mode \\ "in_order") do
    draft = %{
      "meta" => %{"name" => "Calls"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "mode" => mode}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "main"))
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(run.id))
    run
  end

  defp called!(step) do
    assert {:called, ^step, key, call} = assert_hears({:called, ^step, _key, _call})
    {key, call}
  end

  defp ended!(ctx, run) do
    assert_hears(
      %Phoenix.Socket.Broadcast{payload: %{data: %{kind: kind}}}
      when kind in ["run_finished", "run_failed"]
    )

    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  defp of_run(resource, ctx, run),
    do: resource |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)

  defp said(ctx, run, kind),
    do: for(%{kind: ^kind} = line <- of_run(RunEvent, ctx, run), do: line.message)

  test "three restarts in a row cut the same call, and it is made again with its key and its one try",
       ctx do
    restart_server!(@short)
    run = start!(ctx, [call("one"), call("two")])

    keys =
      for _restart <- 1..3 do
        {key, _cut} = called!("one")
        restart_server!(@short)
        key
      end

    {key, call} = called!("one")
    assert [[_idempotency_key]] = Enum.uniq([key | keys])
    send(call, :answer)
    {_key, call} = called!("two")
    send(call, :answer)

    assert %{state: :succeeded} = ended!(ctx, run)

    assert said(ctx, run, "server_stopped") ==
             List.duplicate(
               "The server stopped while \"one\" worked. The run goes on from there.",
               3
             )

    assert [_once] = said(ctx, run, "run_finished")

    assert [%{state: :succeeded, attempt: 1}] =
             for(%{step_id: "one"} = row <- of_run(StepRun, ctx, run), do: row)
  end

  test "a call that must not repeat, cut by a restart, is not made again and says why", ctx do
    restart_server!(@short)
    run = start!(ctx, [call("one", "ignores"), call("two")])
    called!("one")
    restart_server!()

    assert %{state: :failed, error: error} = ended!(ctx, run)
    assert error =~ "The server stopped in the middle of this step."
    refute_received {:called, _step, _key, _call}
  end

  for mode <- ["in_order", "together"] do
    test "a call that ends in the grace is the last one, and the rest of a group #{mode} is done after it",
         ctx do
      run = start!(ctx, for(id <- ~w(one two), do: call(id, "ignores")), unquote(mode))
      calls = if unquote(mode) == "together", do: ~w(one two), else: ~w(one)
      working = for step <- calls, do: step |> called!() |> elem(1)

      stops = :telemetry_test.attach_event_handlers(self(), [[:oban, :engine, :shutdown, :stop]])
      stop = Task.async(fn -> Supervisor.stop(Oban.whereis(Oban), :shutdown) end)

      for queue <- ~w(automation_runs automation_branches) do
        assert_receive {[:oban, :engine, :shutdown, :stop], ^stops, _took,
                        %{meta: %{queue: ^queue}}}
      end

      Enum.each(working, &send(&1, :answer))
      Task.await(stop, :infinity)
      refute_received {:called, _step, _key, _call}

      restart_server!()
      for step <- ~w(one two) -- calls, do: step |> called!() |> elem(1) |> send(:answer)

      assert %{state: :succeeded} = ended!(ctx, run)
      assert [] = said(ctx, run, "server_stopped")
    end
  end

  test "a run whose server was lost says so too", ctx do
    run = start!(ctx, [call("one")])
    called!("one")
    kill_server!()
    start_server!()
    {_key, call} = called!("one")
    send(call, :answer)

    assert %{state: :succeeded} = ended!(ctx, run)
    assert [_once] = said(ctx, run, "server_stopped")
  end

  test "an eval suite cut by a restart goes on at once with the example that has no result",
       ctx do
    test = self()
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    # A run is asked half a minute later, so that several changes ask one.
    Application.put_env(:mishka_automation, MishkaAutomation.Evals, debounce_seconds: 0)

    on_exit(fn ->
      Application.delete_env(:mishka_automation, MishkaAutomation.Evals)
      ProbeEvals.reset()
    end)

    ProbeEvals.play(fn example ->
      send(test, {:tried, self()})
      receive(do: (:answer -> {:ok, %{data: example.input}}))
    end)

    queues = [queues: [automation: 4, knowledge_eval: 1]]
    restart_server!(queues ++ @short)
    suite = Evals.suite!(ctx.site, "probe.once")
    Evals.example!(suite, "one", input: %{"good" => true}, expect: ["probe.says"])
    :ok = MishkaAutomation.Evals.ask("probe.once", ctx.site.id, "hand")

    assert {:tried, _cut} = assert_hears({:tried, _try})
    restart_server!(queues)
    done = :telemetry_test.attach_event_handlers(self(), [[:oban, :job, :stop]])
    assert {:tried, again} = assert_hears({:tried, _try})
    send(again, :answer)

    assert_hears(
      {[:oban, :job, :stop], ref, _took, %{job: %{queue: "knowledge_eval"}, state: :success}}
      when ref == done
    )

    assert %{state: :done, cases: 1, passing: 1} = Evals.last_run(suite)
  end

  test "a job that waits at the door as its server stops is put back: nothing is said, and no try is used",
       ctx do
    :persistent_term.put(Thinks, self())
    :ok = plug_in(:step_types, Steps)
    :ok = Door.open(System.monotonic_time(:millisecond) + :timer.hours(1))

    on_exit(fn ->
      :persistent_term.erase(Thinks)
      Door.open()
    end)

    restart_server!(@short)

    jobs =
      :telemetry_test.attach_event_handlers(self(), [[:oban, :job, :start], [:oban, :job, :stop]])

    on_exit(fn -> :telemetry.detach(jobs) end)

    run =
      start!(ctx, [
        %{
          "id" => "ask",
          "type" => "test.thinks",
          "name" => "ask",
          "retry" => %{"max_attempts" => 1}
        }
      ])

    assert_hears(
      {[:oban, :job, :start], ref, _at, %{job: %{queue: "automation_calls", attempt: 1}}}
      when ref == jobs
    )

    restart_server!(@short)

    assert_hears(
      {[:oban, :job, :stop], ref, _took, %{job: %{queue: "automation_calls"}, state: :snoozed}}
      when ref == jobs
    )

    refute_received {:thinks, _step}
    :ok = Door.open()
    restart_server!()

    assert {:thinks, step} = assert_hears({:thinks, _step})
    send(step, :answer)
    assert %{state: :succeeded} = ended!(ctx, run)
    assert [] = said(ctx, run, "server_stopped")
    assert [%{state: :succeeded, attempt: 1}] = of_run(StepRun, ctx, run)
  end

  test "of all the jobs of a queue one asks it in a second, and the others hear what it said" do
    test = self()
    queue = "calls_#{System.unique_integer([:positive])}"
    began = DateTime.utc_now()

    looks =
      for _job <- 1..50 do
        Task.async(fn ->
          Restart.began(Oban, queue, fn Oban, queue: ^queue ->
            send(test, :asked)
            %{shutdown_started_at: began}
          end)
        end)
      end

    assert began in Task.await_many(looks)
    assert Restart.began(Oban, queue, fn _name, _queue -> send(test, :asked) end) == began
    assert_received :asked
    refute_received :asked
  end

  test "a call gets the whole grace, a step that works 8 seconds of it" do
    assert 15_000 |> Restart.cut_ms(Restart.cut_after(:work)) == 8_000
    assert 15_000 |> Restart.cut_ms(Restart.cut_after(:call)) == 13_000
    assert 1_000 |> Restart.cut_ms(Restart.cut_after(:call)) == 0
  end

  test "the cut comes inside the grace, whatever is set" do
    assert Restart.cut_ms(15_000, 8_000) == 8_000
    assert Restart.cut_ms(15_000, 60_000) == 13_000
    assert Restart.cut_ms(5_000, 8_000) == 3_000
    assert Restart.cut_ms(1_000, 8_000) == 0
  end
end
