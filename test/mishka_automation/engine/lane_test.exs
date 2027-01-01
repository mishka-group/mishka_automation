# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LaneTest do
  @moduledoc """
  The two lanes (`MishkaAutomation.Engine.Lane`): the steps of a run hop between the queue of its work and
  `automation_calls`, each job runs the steps of its own lane, and the run has one job over both.
  """
  # The test's step types are a global event's.
  use MishkaAutomation.Test.Case, async: false
  use Oban.Testing, repo: MishkaAutomation.Repo

  alias MishkaAutomation.Engine.{Advance, Lane}
  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.Resources.Changes.EnqueueAdvance

  doctest MishkaAutomation.Engine.Lane

  defmodule Works do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.works",
      label: "Works",
      summary: "Says that it ran.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Engine.LaneTest.ran(context)
  end

  defmodule Calls do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.calls",
      label: "Calls",
      summary: "Says that it ran, in the call lane.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      lane: :call,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, context), do: MishkaAutomation.Engine.LaneTest.ran(context)
  end

  defmodule Steps do
    @moduledoc false
    def call(%{modules: modules} = data),
      do:
        {:reply,
         %{
           data
           | modules:
               modules ++
                 [MishkaAutomation.Engine.LaneTest.Works, MishkaAutomation.Engine.LaneTest.Calls]
         }}
  end

  def ran(%{step_id: id}) do
    send(:persistent_term.get(__MODULE__), {:step, id})
    {:ok, %{outcome: "ok", output: %{}}}
  end

  @waited [:mishka_cms, :automation_queue, :waited]

  setup :automation_site

  setup do
    :persistent_term.put(__MODULE__, self())
    :ok = plug_in(:step_types, Steps)
    on_exit(fn -> :persistent_term.erase(__MODULE__) end)
  end

  defp step(id, type, group \\ "main"),
    do: %{
      "id" => id,
      "type" => type,
      "name" => id,
      "group" => group,
      "retry" => %{"max_attempts" => 1}
    }

  defp start!(ctx, steps, groups \\ [%{"key" => "main", "name" => "Main"}]) do
    draft = %{
      "meta" => %{"name" => "Lanes"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
  end

  # What the queues did, in order: each job by its queue, and each step that ran in it.
  defp drained do
    ref = watch_telemetry([@waited])
    drain(except: [:automation])
    heard(ref)
  end

  defp heard(ref) do
    receive do
      {@waited, ^ref, _wait, %{queue: queue}} -> [queue | heard(ref)]
      {:step, id} -> [id | heard(ref)]
    after
      0 -> []
    end
  end

  test "a run with an agent's kind of step between working ones hops to the call lane and back",
       ctx do
    run =
      start!(ctx, [
        step("read", "test.works"),
        step("ask", "test.calls"),
        step("ask_again", "test.calls"),
        step("write", "test.works")
      ])

    hops = watch_telemetry([[:mishka_cms, :automation_walk, :yielded]])

    assert drained() == [
             :automation_runs,
             "read",
             :automation_calls,
             "ask",
             "ask_again",
             :automation_runs,
             "write"
           ]

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded

    assert_received {_yielded, ^hops, %{steps_done: 1}, %{step_id: "ask", lane: :call}}
    assert_received {_yielded, ^hops, %{steps_done: 3}, %{step_id: "write", lane: :work}}
    refute_received {[:mishka_cms, :automation_walk, :yielded], ^hops, _done, _hop}
  end

  test "a branch hops too, and its group closes", ctx do
    groups = [%{"key" => "share", "name" => "Share", "mode" => "together"}]

    run =
      start!(
        ctx,
        [step("ask", "test.calls", "share"), step("read", "test.works", "share")],
        groups
      )

    heard = drained()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    assert Enum.count(heard, &(&1 == :automation_branches)) == 2
    assert ["ask"] = for([:automation_calls, step] <- Enum.chunk_every(heard, 2, 1), do: step)
    assert "read" in heard
  end

  test "a run has one job over both queues", ctx do
    run = start!(ctx, [step("ask", "test.calls")])

    assert %{success: 1} = Oban.drain_queue(queue: :automation_runs)
    assert [hopped] = all_enqueued(queue: :automation_calls)
    refute_received {:step, _id}

    :ok = EnqueueAdvance.enqueue(run, ctx.admin)
    :ok = EnqueueAdvance.enqueue(run, ctx.admin, successor: true)
    :ok = EnqueueAdvance.enqueue(run, nil, lane: :call)

    assert [^hopped] = all_enqueued(queue: :automation_calls)
    assert [] = all_enqueued(queue: :automation_runs)
  end

  test "work no queue runs takes every step", ctx do
    run = start!(ctx, [step("read", "test.works"), step("ask", "test.calls")])

    assert %{state: :succeeded} = Advance.run(run, ctx.admin)
    assert_received {:step, "read"}
    assert_received {:step, "ask"}
  end

  test "every shipped step type has a lane, and the ones that ask a model have the call lane" do
    for module <- Plugins.all(:step_types), %{key: key, lane: lane} = Plugins.values(module) do
      assert lane ==
               if(String.starts_with?(key, "ai.") or key == "test.calls", do: :call, else: :work),
             "#{key} runs in #{lane}"
    end

    assert Lane.of_step(%{"type" => "no.longer.here"}) == :work
  end

  test "a step type is refused with a lane that is not one" do
    assert {:error, _why} =
             StepType.builder(%{
               key: "my_extension.odd",
               label: "Odd",
               summary: "Odd.",
               kind: :tool,
               effect: :none,
               outcomes: ["ok"],
               lane: :express
             })
  end
end
