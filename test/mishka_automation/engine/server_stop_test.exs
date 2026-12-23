# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ServerStopTest do
  @moduledoc """
  A run outlives the server (#11): five steps that each call an outside service, and the server is
  killed at every one of them, just before the step calls, in the middle of its call, or after its
  answer and before the engine wrote it down (`MishkaAutomation.Test.RealQueues.kill_server!/0`).
  Each time it comes back the run goes on, and the service, which knows a call by its key, does each
  step's work once. A step whose service ignores the key is never called a second time. Run with
  `--repeat-until-failure 300`.
  """
  use MishkaAutomation.Test.RealQueues, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{RunEvent, StepRun, Topics, Wait}

  @moduletag :capture_log
  @steps ~w(one two three four five)
  @piece [:mishka_cms, :automation_piece]

  setup :set_req_test_to_shared

  # Where the server is killed: `{point, step}`, once each.
  setup do
    test = self()
    kills = :ets.new(:kills, [:public, :set])
    done = :ets.new(:done, [:public, :set])

    stub_net(fn conn ->
      [step] = conn.path_info
      [key] = Plug.Conn.get_req_header(conn, "idempotency-key")
      :ets.insert_new(done, {key, step, 0})
      :ets.update_counter(done, key, {3, 1})
      send(test, {:called, step})
      held(test, kills, :during, step)
      Req.Test.json(conn, %{"done" => step})
    end)

    name = "server-stop-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      name,
      [@piece ++ [:start], @piece ++ [:stop]],
      fn
        _start, %{system_time: _at}, %{step_id: step}, _config -> held(test, kills, :before, step)
        _stop, _took, %{step_id: step}, _config -> held(test, kills, :answered, step)
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
    %{kills: kills, done: done}
  end

  # The process works until its server is killed, when the test asked for a stop there.
  defp held(test, kills, point, step) do
    case :ets.take(kills, {point, step}) do
      [] ->
        :ok

      [_asked] ->
        send(test, {:held, point, step})
        Process.sleep(:infinity)
    end
  end

  defp step(id, receiver) do
    %{
      "id" => id,
      "type" => "http",
      "name" => id,
      "group" => "main",
      "settings" => %{
        "url" => "http://93.184.215.14/#{id}",
        "method" => "POST",
        "receiver" => receiver
      },
      "retry" => %{"max_attempts" => 3, "backoff_seconds" => 1}
    }
  end

  # Starts a run of the five steps, `receivers` naming those that do not honour their key, killed
  # at `kills`.
  defp start!(ctx, kills, receivers \\ %{}) do
    for kill <- kills, do: :ets.insert(ctx.kills, {kill})

    draft = %{
      "meta" => %{"name" => "Five calls"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => Enum.map(@steps, &step(&1, Map.get(receivers, &1, "honours")))
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(run.id))
    run
  end

  # Hears the calls before the one the server is killed at, then kills it.
  defp stopped_at!(point, step, before \\ []) do
    for step <- before, do: assert_hears({:called, ^step})
    assert_hears({:held, ^point, ^step})
    kill_server!()
  end

  defp ended!(ctx, run) do
    assert_hears(
      %Phoenix.Socket.Broadcast{payload: %{data: %{kind: kind}}}
      when kind in ["run_finished", "run_failed"]
    )

    :ok = stop_supervised(Oban)
    MishkaAutomation.get_run!(run.id, ctx.opts).state
  end

  # How often the service was called for each step; its work is done once for each key.
  defp calls(ctx) do
    done = :ets.tab2list(ctx.done)
    for {_key, step, calls} <- done, into: %{}, do: {step, calls}
  end

  defp of_run(resource, ctx, run),
    do: resource |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)

  for {point, calls} <- [before: 1, answered: 1, during: 2] do
    test "killed #{point} every one of five steps, the run finishes and each work is done once",
         ctx do
      run = start!(ctx, for(step <- @steps, do: {unquote(point), step}))

      for step <- @steps do
        stopped_at!(unquote(point), step)
        start_server!()
      end

      assert ended!(ctx, run) == :succeeded
      assert length(:ets.tab2list(ctx.done)) == 5
      assert calls(ctx) == Map.new(@steps, &{&1, unquote(calls)})

      ended = for %{state: :succeeded} = done <- of_run(StepRun, ctx, run), do: done.step_id
      assert Enum.sort(ended) == Enum.sort(@steps)
      assert [_once] = for(%{kind: "run_finished"} = line <- of_run(RunEvent, ctx, run), do: line)
      assert [] = for(%{state: :open} = wait <- of_run(Wait, ctx, run), do: wait)
    end
  end

  test "a step that must not repeat, killed in the middle of its call, is not called again",
       ctx do
    run = start!(ctx, [{:during, "three"}], %{"three" => "ignores"})
    stopped_at!(:during, "three", ~w(one two))
    start_server!()

    state = ended!(ctx, run)
    assert {state, calls(ctx)} == {:failed, %{"one" => 1, "two" => 1, "three" => 1}}
    assert [] = of_run(Wait, ctx, run)

    assert [%{state: :failed}] =
             for(%{step_id: "three"} = row <- of_run(StepRun, ctx, run), do: row)
  end

  for point <- [:before, :answered] do
    test "a step that must not repeat, killed #{point} its call, is called once and the run goes on",
         ctx do
      run = start!(ctx, [{unquote(point), "three"}], %{"three" => "ignores"})
      stopped_at!(unquote(point), "three", ~w(one two))
      start_server!()

      assert ended!(ctx, run) == :succeeded
      assert calls(ctx) == Map.new(@steps, &{&1, 1})
    end
  end
end
