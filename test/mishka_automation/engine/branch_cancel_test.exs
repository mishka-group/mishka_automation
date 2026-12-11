# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BranchCancelTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.Work

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    Work.reset()
  end

  setup :automation_site

  defp start!(ctx, steps, items) do
    draft = %{
      "meta" => %{"name" => "Cancel"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items"}
        }
      ],
      "steps" => steps
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

    start_run!(
      %{workflow_id: workflow.id, input: %{"items" => items}},
      opts(ctx)
    )
  end

  defp branches(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_branches!()
      |> Enum.filter(&(&1.run_id == run.id))
      |> Enum.map(& &1.state)

  defp gate(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_step_runs!()
      |> Enum.find(&(&1.run_id == run.id and &1.type == "for_each"))

  test "cancelling a run whose items wait for people closes their cards and skips the branches",
       ctx do
    approval = %{
      "id" => "ask",
      "group" => "each",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "This one?", "answered_by" => ["role:publisher"]}
    }

    run = start!(ctx, [approval], ["a", "b"])
    drain()
    assert branches(ctx, run) == [:waiting, :waiting]

    {:ok, _} =
      MishkaAutomation.cancel_run(MishkaAutomation.get_run!(run.id, opts(ctx)), opts(ctx))

    drain()

    assert branches(ctx, run) == [:skipped, :skipped]
    assert %{closed_as: :cancelled, closed_reason: :cancelled} = gate(ctx, run)

    waits = ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))
    assert Enum.all?(waits, &(&1.state == :cancelled))
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :cancelled
  end

  test "a branch whose run was cancelled before its job ran stops at its checkpoint and runs no step",
       ctx do
    work = %{"id" => "get", "group" => "each", "type" => "test.work", "name" => "Get"}
    run = start!(ctx, [work], [1, 2])
    Oban.drain_queue(queue: :automation_runs)
    assert branches(ctx, run) == [:ready, :ready]

    {:ok, _} =
      MishkaAutomation.cancel_run(MishkaAutomation.get_run!(run.id, opts(ctx)), opts(ctx))

    Oban.drain_queue(queue: :automation_branches)

    assert Work.effects() == %{}
    drain()
    assert branches(ctx, run) == [:skipped, :skipped]
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :cancelled
  end
end
