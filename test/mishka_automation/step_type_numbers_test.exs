# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeNumbersTest do
  @moduledoc """
  Which step types a workflow holds is kept as its draft and its live version change, so "Used by"
  is one indexed read (#63); a step type's numbers on a site come from its step runs in one query,
  and a type that never ran says so.
  """
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.{StepRun, Workflow}
  alias MishkaAutomation.StepType.Page.Numbers

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    %{site: site, other: other, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp step(id, type, settings),
    do: %{"id" => id, "group" => "main", "type" => type, "name" => id, "settings" => settings}

  defp delay(id), do: step(id, "delay", %{"seconds" => 1})
  defp check(id), do: step(id, "health_check", %{"url" => "https://example.com"})

  defp draft(steps) do
    %{
      "meta" => %{"name" => "Ops"},
      "trigger" => %{"type" => "manual"},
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
      MishkaAutomation.create_workflow!(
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
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))

    for {state, ms, n} <-
          [succeeded: 100, succeeded: 300, succeeded: 200, failed: 50] |> with_n() do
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

    ref = :telemetry_test.attach_event_handlers(self(), [Numbers.event()])

    assert {:ok, numbers} = Numbers.read("probe.kind", ctx.site.id)
    assert numbers.runs_today == 4
    assert numbers.usual_ms == 200
    assert numbers.failed_share == 0.25
    assert_receive {_event, ^ref, %{runs_today: 4}, %{key: "probe.kind"}}

    assert {:ok, %{runs_today: 0, usual_ms: nil, failed_share: nil}} =
             Numbers.read("probe.kind", ctx.other.id)

    assert {:ok, %{runs_today: 0, usual_ms: nil, failed_share: nil}} =
             Numbers.read("never.ran", ctx.site.id)
  end

  defp with_n(list),
    do: list |> Enum.with_index() |> Enum.map(fn {{state, ms}, n} -> {state, ms, n} end)
end
