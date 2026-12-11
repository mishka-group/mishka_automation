# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.BothModesTest do
  @moduledoc """
  The two walkers agree (#142): one table of graphs (a condition either way, a loop that ends at
  its cap, a loop whose cap takes the next path, a failure that follows its error pipe, a failure
  with no pipe), each published and run durable and in memory: the same steps in the same
  order, the same outcome and the same last output.
  """
  # The sites list is one global setting; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Plan
  alias MishkaCmsCore.Settings

  @step [:mishka_cms, :automation_memory, :step, :stop]

  setup do
    ctx = automation_site(%{})
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    MishkaAutomation.Test.Memory.gate_heard()
    ctx
  end

  defp step(id, type, settings),
    do: %{
      "id" => id,
      "group" => id,
      "name" => id,
      "type" => type,
      "settings" => settings,
      "retry" => %{"max_attempts" => 1, "backoff_seconds" => 1}
    }

  @holds %{"rules" => [%{"path" => "input.go", "op" => "eq", "value" => true}]}
  @always %{"rules" => [%{"path" => "input.never", "op" => "empty"}]}
  @said %{"message" => "said {{input.go}}"}

  defp graphs do
    [
      {"a condition that holds goes on",
       [step("check", "condition", @holds), step("said", "flow.log", @said)],
       [%{"from" => "check", "to" => "said", "on" => "true"}], %{"go" => true}},
      {"a condition that does not hold ends there",
       [step("check", "condition", @holds), step("said", "flow.log", @said)],
       [%{"from" => "check", "to" => "said", "on" => "true"}], %{"go" => false}},
      {"a loop ends at its cap", [step("check", "condition", @always)],
       [
         %{
           "from" => "check",
           "to" => "check",
           "on" => "true",
           "max_visits" => 2,
           "at_cap" => "pipe"
         }
       ], %{}},
      {"a loop's cap takes the next pipe",
       [step("check", "condition", @always), step("said", "flow.log", @said)],
       [
         %{
           "from" => "check",
           "to" => "check",
           "on" => "true",
           "max_visits" => 2,
           "at_cap" => "pipe",
           "condition" => %{
             "value" => "steps.check.output.holds",
             "is" => "eq",
             "compared_with" => "true"
           }
         },
         %{"from" => "check", "to" => "said", "on" => "true"}
       ], %{"go" => 1}},
      {"a failure follows its error pipe",
       [step("fails", "script.lua", %{"code" => "error('no')"}), step("said", "flow.log", @said)],
       [%{"from" => "fails", "to" => "said", "on" => "error"}], %{"go" => 2}},
      {"a failure with no pipe fails the run",
       [step("fails", "script.lua", %{"code" => "error('no')"})], [], %{}}
    ]
  end

  @names [
    "a condition that holds goes on",
    "a condition that does not hold ends there",
    "a loop ends at its cap",
    "a loop's cap takes the next pipe",
    "a failure follows its error pipe",
    "a failure with no pipe fails the run"
  ]

  defp draft(steps, pipes, mode) do
    %{
      "meta" => %{"name" => "Both"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(%{"id" => id} <- steps, do: %{"key" => id, "name" => id}),
      "steps" => steps,
      "pipes" => pipes,
      "limits" => %{"run_mode" => mode, "level" => 4, "memory" => %{"step_events" => true}}
    }
  end

  defp durable(ctx, steps, pipes, input) do
    workflow =
      published_workflow!(
        %{project_id: ctx.project.id, draft: draft(steps, pipes, "durable")},
        opts(ctx)
      )

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    walked = step_runs(run, opts(ctx))
    last = List.last(walked)

    {outcome(run.state), Enum.map(walked, & &1.step_id), last.output}
  end

  defp outcome(:succeeded), do: :ok
  defp outcome(:failed), do: :failed

  defp memory(ctx, steps, pipes, input) do
    workflow =
      published_workflow!(
        %{project_id: ctx.project.id, draft: draft(steps, pipes, "memory")},
        opts(ctx)
      )

    {:ok, plan} = Plan.fetch(workflow.live_version_id)
    ref = watch_telemetry([@step])

    {outcome, answer} = Memory.call(plan, input)
    :telemetry.detach(ref)

    {outcome, walked(ref, []), answer[:output]}
  end

  # The run's task told each step before it answered, so every one is in the mailbox already.
  defp walked(ref, walked) do
    receive do
      {@step, ^ref, _measurements, %{step_id: step_id}} -> walked(ref, [step_id | walked])
    after
      0 -> Enum.reverse(walked)
    end
  end

  for {name, index} <- Enum.with_index(@names) do
    @index index

    test "#{name}: the same in both modes", ctx do
      {name, steps, pipes, input} = Enum.at(graphs(), @index)
      assert name == unquote(name)

      {outcome, walked, output} = durable(ctx, steps, pipes, input)
      {memory_outcome, memory_walked, memory_output} = memory(ctx, steps, pipes, input)

      assert memory_outcome == outcome
      assert memory_walked == walked

      if outcome == :ok,
        do: assert(Map.drop(memory_output, ["made"]) == Map.drop(output || %{}, ["made"]))
    end
  end
end
