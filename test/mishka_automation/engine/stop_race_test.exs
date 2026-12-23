# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StopRaceTest do
  @moduledoc """
  A stop and the end of what it stops, in the same moment (#319): each in its own transaction on its
  own connection, and the engine's jobs on real queues (`MishkaAutomation.Test.RealQueues`). Run
  with `--repeat-until-failure 300`.
  """
  use MishkaAutomation.Test.RealQueues, async: false

  require Ash.Query

  alias MishkaAutomation.Resources.Actions.EndWork
  alias MishkaAutomation.{RunEvent, StepRun, Wait}
  alias MishkaAutomation.Test.AtWork

  @ok {:ok, %{outcome: "ok", output: %{"n" => 1}}}

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.AtWorkSteps)
    AtWork.listen()
    :ok
  end

  defp watch(events) do
    ref = :telemetry_test.attach_event_handlers(self(), events)
    on_exit(fn -> :telemetry.detach(ref) end)
    ref
  end

  defp at_work(id, extra \\ %{}),
    do: Map.merge(%{"id" => id, "type" => "test.at_work", "name" => id, "group" => "main"}, extra)

  defp workflow!(ctx, steps, group \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Stop"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [Map.merge(%{"key" => "main", "name" => "Main"}, group)],
      "steps" => steps
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(ctx.opts)
    |> at_level!(4)
  end

  defp start!(ctx, workflow, input \\ %{}),
    do: start_run!(%{workflow_id: workflow.id, input: input}, ctx.opts)

  defp reload(run, ctx), do: MishkaAutomation.get_run!(run.id, ctx.opts)

  defp of_run(resource, ctx, run),
    do: resource |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)

  # What the run's journal says of its end, as its page hears it.
  defp hear(run),
    do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, MishkaAutomation.Topics.run_events(run.id))

  # The run ended, the stop did what it does after its commit, and no job works any more: what the
  # rows say now is what they stay.
  defp still!(run, stop, ref) do
    assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %{kind: kind}}}
                   when kind in ["run_finished", "run_failed", "run_cancelled"]

    id = run.id

    if match?({:ok, _stopped}, stop),
      do: assert_receive({_event, ^ref, _n, %{run_id: ^id}})

    :ok = stop_supervised(Oban)
  end

  # Exactly one of the two ended the run, and the row, the journal and the waits all say which.
  defp one_won(ctx, run, stop) do
    ended = reload(run, ctx)
    kinds = RunEvent |> of_run(ctx, run) |> Enum.map(& &1.kind)
    ends = Enum.filter(kinds, &(&1 in ~w(run_finished run_failed run_cancelled)))

    case stop do
      {:ok, _stopped} ->
        assert ended.state == :cancelled
        assert ends == ["run_cancelled"]

      {:error, error} ->
        assert Exception.message(error) =~ "had already ended"
        assert ended.state in [:succeeded, :failed]
        assert [one] = ends
        refute one == "run_cancelled"
    end

    assert Wait |> of_run(ctx, run) |> Enum.filter(&(&1.state == :open)) == []
    assert StepRun |> of_run(ctx, run) |> Enum.filter(&(&1.state == :running)) == []
    ended.state
  end

  for {name, group, answer} <- [
        {"a step that answers", %{}, @ok},
        {"a step that fails", %{}, {:error, %{message: "Never.", retryable: false}}},
        {"a step that fails with a try left", %{}, {:error, "It broke."}},
        {"a step that asks to be called again", %{}, {:ok, %{continue: %{"at" => 1}}}},
        {"a step that asks to wait", %{},
         {:ok, %{wait: %{until: ~U[2099-01-01 00:00:00.000000Z]}}}},
        {"the last branch of a group", %{"mode" => "for_each"}, @ok}
      ] do
    test "#{name} and the stop in the same moment: exactly one of them wins", ctx do
      group =
        case unquote(Macro.escape(group)) do
          %{"mode" => mode} ->
            %{"mode" => mode, "rules" => %{"items" => "input.items", "lane" => "item"}}

          plain ->
            plain
        end

      ref = watch([EndWork.ended_event()])
      run = start!(ctx, workflow!(ctx, [at_work("only")], group), %{"items" => [1]})
      hear(run)
      assert_receive {:at_work, "only", working}
      going = reload(run, ctx)

      stop = Task.async(fn -> MishkaAutomation.cancel_run(going, ctx.opts) end)
      AtWork.finish(working, unquote(Macro.escape(answer)))
      stop = Task.await(stop)

      still!(run, stop, ref)
      one_won(ctx, run, stop)
    end
  end

  test "a card's answer and the stop in the same moment: no deadlock, and the run stops", ctx do
    ref = watch([EndWork.ended_event(), [:mishka_cms, :automation_wait, :opened]])

    ask = %{
      "type" => "approval",
      "settings" => %{"prompt" => "Go?", "answered_by" => ["role:owner"]}
    }

    run = start!(ctx, workflow!(ctx, [at_work("ask", ask), at_work("next")]))
    hear(run)
    id = run.id
    assert_receive {[_, :automation_wait, :opened], ^ref, _n, %{run_id: ^id}}
    [card] = of_run(Wait, ctx, run)
    going = reload(run, ctx)

    answer =
      Task.async(fn ->
        MishkaAutomation.answer_wait(card, %{"answer" => "approved"}, ctx.opts)
      end)

    stop = MishkaAutomation.cancel_run(going, ctx.opts)
    answered = Task.await(answer)

    still!(run, stop, ref)
    one_won(ctx, run, stop)
    assert {:ok, _stopped} = stop
    for {:error, error} <- [answered], do: refute(Exception.message(error) =~ "deadlock")
  end

  test "the stop ends the step's own process, and no try follows", ctx do
    ref = watch([EndWork.ended_event()])

    run =
      start!(
        ctx,
        workflow!(ctx, [at_work("only", %{"retry" => %{"max_attempts" => 3}})])
      )

    hear(run)
    assert_receive {:at_work, "only", working}
    step = Process.monitor(working)

    assert {:ok, _stopped} = stop = MishkaAutomation.cancel_run(reload(run, ctx), ctx.opts)
    assert_receive {:DOWN, ^step, :process, ^working, _reason}

    still!(run, stop, ref)
    one_won(ctx, run, stop)
    assert [%{state: :cancelled, attempt: 1}] = of_run(StepRun, ctx, run)
    refute_received {:at_work, _step, _pid}
  end
end
