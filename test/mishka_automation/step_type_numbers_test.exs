# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeNumbersTest do
  @moduledoc """
  Which step types a workflow holds is kept as its draft and its live version change, so "Used by"
  is one indexed read (#63); a step type's numbers on a site come from its step runs in one query,
  and a type that never ran says so.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{StepRun, Workflow}
  alias MishkaAutomation.StepType.Page.Numbers

  setup :automation_site

  setup do
    %{other: create_site!()}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "group" => "main", "type" => type, "name" => id, "settings" => settings}

  defp delay(id), do: step(id, "delay", %{"seconds" => 1})
  defp check(id), do: step(id, "health_check", %{"url" => "https://example.com"})

  defp draft(steps) do
    %{
      "meta" => %{"name" => "Ops"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => steps
    }
  end

  defp holding(ctx, key) do
    Workflow
    |> Ash.Query.for_read(:holding_step_type, %{key: key}, opts(ctx))
    |> Ash.read!(opts(ctx))
    |> Enum.map(& &1.id)
  end

  test "a workflow holds the types of its draft and of its live version", ctx do
    workflow =
      create_workflow!(
        %{project_id: ctx.project.id, draft: draft([delay("wait")])},
        opts(ctx)
      )

    assert workflow.step_types == ["delay"]
    assert workflow.live_step_types == []

    live = MishkaAutomation.publish_workflow!(workflow, opts(ctx))
    assert live.live_step_types == ["delay"]

    changed = MishkaAutomation.save_draft!(live, draft([check("look")]), opts(ctx))
    assert Enum.sort(changed.step_types) == ["delay", "health_check"]
    assert changed.live_step_types == ["delay"]

    assert holding(ctx, "delay") == [workflow.id]
    assert holding(ctx, "health_check") == [workflow.id]
    assert holding(ctx, "http") == []
    assert {:ok, 1} = Numbers.used_by("delay", ctx.site.id)
    assert {:ok, 0} = Numbers.used_by("delay", ctx.other.id)

    published = MishkaAutomation.publish_workflow!(changed, opts(ctx))
    assert published.step_types == ["health_check"]
    assert holding(ctx, "delay") == []

    MishkaAutomation.archive_workflow!(published, opts(ctx))
    assert holding(ctx, "health_check") == []
    assert {:ok, 0} = Numbers.used_by("health_check", ctx.site.id)
  end

  test "a type's numbers come from its step runs; one that never ran reads nothing", ctx do
    workflow =
      %{project_id: ctx.project.id, draft: draft([delay("wait")])}
      |> published_workflow!(opts(ctx))

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    for {state, ms, n} <-
          [succeeded: 100, succeeded: 300, succeeded: 200, succeeded: 0, failed: 50]
          |> with_n() do
      Ash.Seed.seed!(StepRun, %{
        site_id: ctx.site.id,
        run_id: run.id,
        step_id: "probe",
        type: "probe.kind",
        key: "k#{n}",
        execution_id: "e#{n}",
        state: state,
        run_ms: ms
      })
    end

    ref = watch_telemetry([Numbers.event()])

    assert {:ok, numbers} = Numbers.read("probe.kind", ctx.site.id)
    assert numbers.runs_today == 5
    assert numbers.usual_ms == 200
    assert numbers.failed_share == 0.2
    assert_receive {_event, ^ref, %{runs_today: 5}, %{key: "probe.kind"}}

    assert {:ok, %{runs_today: 0, usual_ms: nil, failed_share: nil}} =
             Numbers.read("probe.kind", ctx.other.id)

    assert {:ok, %{runs_today: 0, usual_ms: nil, failed_share: nil}} =
             Numbers.read("never.ran", ctx.site.id)
  end

  test "a settled step keeps the time its calls ran, each piece adding its own", ctx do
    workflow =
      %{project_id: ctx.project.id, draft: draft([delay("wait")])}
      |> published_workflow!(opts(ctx))

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    step_run =
      Ash.Seed.seed!(StepRun, %{
        site_id: ctx.site.id,
        run_id: run.id,
        step_id: "probe",
        type: "probe.kind",
        key: "timed",
        execution_id: "timed",
        state: :running
      })

    settle = fn step_run, params ->
      step_run
      |> Ash.Changeset.for_update(:settle, params, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!(authorize?: false)
    end

    waited = settle.(step_run, %{state: :waiting, ran_ms: 40})
    assert waited.run_ms == 40

    done = settle.(waited, %{state: :succeeded, ran_ms: 25})
    assert done.run_ms == 65

    assert settle.(done, %{state: :succeeded}).run_ms == 65
  end

  defp with_n(list),
    do: list |> Enum.with_index() |> Enum.map(fn {{state, ms}, n} -> {state, ms, n} end)
end
