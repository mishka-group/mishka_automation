# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.SubflowTest do
  @moduledoc """
  "Run another workflow": a step starts a child run of another workflow with its input filled
  from the run, waits for it, and goes on with how it ended; the child keeps its parent and its
  place in the chain, a child that only parks wakes nothing, a run again of the job starts no
  second child, the sandbox starts nothing, and a chain stops at the site's depth.
  """
  # The job queue and the telemetry handlers are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Run, StepRun, Wait}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Settings

  require Ash.Query

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(name: "Subflows", actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project, opts: [actor: admin, tenant: site.id]}
  end

  defp workflow!(ctx, name, steps) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "g"))
    }

    published_workflow!([name: name, project_id: ctx.project.id, draft: draft], ctx.opts)
  end

  defp subflow_step(workflow_id, input \\ %{}),
    do: %{
      "id" => "sub",
      "type" => "flow.subflow",
      "name" => "Run the child",
      "retry" => %{"max_attempts" => 1},
      "settings" => %{"workflow_id" => workflow_id, "input" => input}
    }

  defp work_step(id \\ "w"),
    do: %{"id" => id, "type" => "test.work", "name" => "Work", "retry" => %{"max_attempts" => 1}}

  defp wait_step,
    do: %{"id" => "wait", "type" => "delay", "name" => "Wait", "settings" => %{"seconds" => 600}}

  defp runs(ctx, workflow),
    do: Run |> Ash.Query.filter(workflow_id == ^workflow.id) |> Ash.read!(ctx.opts)

  defp step(ctx, run, id),
    do:
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == ^id)
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(1)
      |> Ash.read_one!(ctx.opts)

  defp run!(ctx, run), do: Ash.get!(Run, run.id, ctx.opts)

  test "the child runs with its input filled, and the step goes on with what it did", ctx do
    child = workflow!(ctx, "Child", [work_step()])

    parent =
      workflow!(ctx, "Parent", [
        subflow_step(child.id, %{"order" => "{{input.order}}", "note" => "Order {{input.order}}"})
      ])

    run = start_run!(%{workflow_id: parent.id, input: %{"order" => 42}}, ctx.opts)
    drain()

    assert run!(ctx, run).state == :succeeded
    assert [started] = runs(ctx, child)
    assert started.state == :succeeded
    assert started.parent_run_id == run.id
    assert started.started_by_kind == :workflow
    assert started.signal_depth == 1
    assert started.input == %{"order" => 42, "note" => "Order 42"}

    sub = step(ctx, run, "sub")
    assert sub.outcome == "succeeded"

    assert %{"run_id" => child_run_id, "state" => "succeeded", "steps" => %{"w" => w}} =
             sub.output

    assert child_run_id == started.id
    assert w["outcome"] == "ok"

    assert [%{kind: :subflow, state: :answered, child_run_id: ^child_run_id}] =
             Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)
  end

  test "a child that failed answers failed, with its error", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id, %{"fail_steps" => ["w"]})])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    assert [%{state: :failed}] = runs(ctx, child)
    sub = step(ctx, run, "sub")
    assert sub.outcome == "failed"
    assert %{"state" => "failed", "error" => error} = sub.output
    assert error =~ "step w failed"
  end

  test "a child that parks wakes nothing; once it is stopped the step answers failed", ctx do
    child = workflow!(ctx, "Child", [wait_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    assert [%{state: :waiting} = started] = runs(ctx, child)
    assert run!(ctx, run).state == :waiting

    {:ok, _stopped} = MishkaAutomation.cancel_run(started, ctx.opts)
    drain()

    assert run!(ctx, run).state == :succeeded
    assert %{outcome: "failed", output: %{"state" => "cancelled"}} = step(ctx, run, "sub")
  end

  test "the run's page data links the child to its parent and back", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    [started] = runs(ctx, child)
    loaded = Ash.load!(run!(ctx, run), [:child_count, :child_runs], ctx.opts)
    assert loaded.child_count == 1
    assert [%{id: id}] = loaded.child_runs
    assert id == started.id
    assert Ash.load!(started, :parent_run, ctx.opts).parent_run.id == run.id
  end

  test "in the sandbox the step is written down and no child starts", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id, %{"a" => "{{input.a}}"})])

    run = start_run!(%{workflow_id: parent.id, sandbox: true, input: %{"a" => 1}}, ctx.opts)
    drain()

    sub = step(ctx, run, "sub")
    assert sub.recorded
    assert sub.output["would"] == %{"workflow_id" => child.id, "input" => %{"a" => 1}}
    assert runs(ctx, child) == []
  end

  test "a workflow that is not live fails the step with why, and starts nothing", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    {:ok, _paused} = MishkaAutomation.pause_workflow(child, ctx.opts)
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    assert run!(ctx, run).state == :failed

    assert %{state: :failed, error: "A paused workflow starts nothing." <> _} =
             step(ctx, run, "sub")

    assert runs(ctx, child) == []
    assert Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts) == []
  end

  test "a chain of workflows stops at the site's depth", ctx do
    Settings.put(Defaults.setting_keys().event_depth, 1, site_id: ctx.site.id)

    on_exit(fn ->
      Settings.put(Defaults.setting_keys().event_depth, nil, site_id: ctx.site.id)
    end)

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_subflow, :too_deep]
      ])

    last = workflow!(ctx, "Last", [work_step()])
    middle = workflow!(ctx, "Middle", [subflow_step(last.id)])
    first = workflow!(ctx, "First", [subflow_step(middle.id)])

    run = start_run!(%{workflow_id: first.id}, ctx.opts)
    drain()

    assert [%{signal_depth: 1, state: :failed} = deep] = runs(ctx, middle)
    assert step(ctx, deep, "sub").error =~ "the site stops at 1"
    assert runs(ctx, last) == []
    assert %{outcome: "failed"} = step(ctx, run, "sub")

    assert_received {[:mishka_cms, :automation_subflow, :too_deep], ^ref, %{},
                     %{depth: 2, limit: 1}}
  end

  test "a first job that runs twice starts one child and opens one wait", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)

    _crashed_before_its_write = MishkaAutomation.Engine.Advance.run(run, ctx.admin)
    drain()

    assert [%{state: :succeeded}] = runs(ctx, child)
    assert run!(ctx, run).state == :succeeded

    assert [%{state: :answered}] =
             Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)
  end
end
