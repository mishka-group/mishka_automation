# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.SubflowTest do
  @moduledoc """
  "Run another workflow": a step starts a child run of another workflow with its input filled
  from the run, waits for it, and goes on with how it ended; the child keeps its parent and its
  place in the chain, a child that only parks wakes nothing, a run again of the job starts no
  second child, a child that starts nothing is waited for and refuses a publish, the sandbox starts nothing, and a chain stops at the site's depth.
  """
  # The job queue and the telemetry handlers are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Resources.Actions.StopChildren
  alias MishkaAutomation.{Run, Scope, StepRun, Wait}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Subflow
  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Workflow.Called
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
    draft = draft(name, steps)
    published_workflow!([name: name, project_id: ctx.project.id, draft: draft], ctx.opts)
  end

  defp draft(name, steps),
    do: %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "g"))
    }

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

  test "a rule that never allows runs.start, a tool, stops the step that starts a workflow",
       ctx do
    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])
    {:ok, _rule} = MishkaAutomation.block_step("runs.start", "A person starts it.", ctx.opts)

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    assert %{state: :cancelled, error: error} = Ash.get!(Run, run.id, ctx.opts)
    assert error =~ "A person starts it"
    assert runs(ctx, child) == []

    assert [%{level_gate: :blocked, blocked_by: "runs.start"}] =
             StepRun |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)
  end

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

  test "a start waits while the workflow it runs is paused, and goes on once that is on again",
       ctx do
    child = workflow!(ctx, "Child", [work_step()])
    {:ok, paused} = MishkaAutomation.pause_workflow(child, ctx.opts)
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    assert %{state: :held, held_for: :needs, needs: ["workflow:" <> _child]} = run!(ctx, run)
    assert runs(ctx, child) == []

    {:ok, _on} = MishkaAutomation.resume_workflow(paused, ctx.opts)
    drain()

    assert run!(ctx, run).state == :succeeded
    assert [%{state: :succeeded}] = runs(ctx, child)
  end

  for who <- [:site_admin, :master] do
    test "a start that waits for a draft goes on once that is published from its page (#{who})",
         ctx do
      child = workflow!(ctx, "Child", [work_step()])
      parent = workflow!(ctx, "Parent", [subflow_step(child.id)])
      draft = Ash.Seed.update!(child, %{state: :draft, live_version_id: nil})

      run = start_run!(%{workflow_id: parent.id}, ctx.opts)
      drain()
      assert %{state: :held, needs: ["workflow:" <> _child]} = run!(ctx, run)

      # Its to-do list asks for a sandbox run first.
      start_run!(%{workflow_id: draft.id, sandbox: true}, ctx.opts)

      actor =
        if unquote(who) == :master, do: create_user_with_permissions!(["*"]), else: ctx.admin

      assert {:ok, %{state: :active}} = Scope.update(draft, :go_live, %{}, actor)

      drain()
      assert run!(ctx, run).state == :succeeded
      assert Enum.any?(runs(ctx, child), &(&1.parent_run_id == run.id and &1.state == :succeeded))
    end
  end

  test "a workflow nobody waits for goes live with no job", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    _parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

    assert %{success: 0, failure: 0} = Oban.drain_queue(queue: :automation)
  end

  test "a run under way waits at the step for a child archived meanwhile", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [wait_step(), subflow_step(child.id)])

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()
    {:ok, archived} = MishkaAutomation.archive_workflow(child, %{reason: "Old"}, ctx.opts)

    [timer] = Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)

    timer
    |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    drain()
    assert run!(ctx, run).state == :waiting
    assert runs(ctx, child) == []

    {:ok, back} = MishkaAutomation.unarchive_workflow(archived, ctx.opts)
    {:ok, _on} = MishkaAutomation.resume_workflow(back, ctx.opts)
    drain()

    assert run!(ctx, run).state == :succeeded
    assert [%{state: :succeeded}] = runs(ctx, child)
  end

  describe "a publish" do
    test "is refused while the workflow it runs is archived, never published or gone", ctx do
      child = workflow!(ctx, "Child", [work_step()])
      {:ok, _archived} = MishkaAutomation.archive_workflow(child, %{reason: "Old"}, ctx.opts)
      assert refused(ctx, child.id) =~ ~s(The workflow "Child" it runs is archived. Restore it)

      draft = create_workflow!([name: "Never", project_id: ctx.project.id], ctx.opts)
      assert refused(ctx, draft.id) =~ ~s(The workflow "Never" it runs was never published)
      assert refused(ctx, Ash.UUID.generate()) =~ "The workflow it runs is not on this site"

      other = create_site!()
      theirs = create_workflow!([name: "Theirs"], actor: admin!(other), tenant: other.id)
      assert refused(ctx, theirs.id) =~ "The workflow it runs is not on this site"
    end

    test "is not refused for a paused one, nor for a workflow that runs itself", ctx do
      child = workflow!(ctx, "Child", [work_step()])
      {:ok, _paused} = MishkaAutomation.pause_workflow(child, ctx.opts)
      assert [%{holds?: false, message: message}] = found(ctx, child.id)
      assert unmarked(message) == ~s(The workflow "Child" it runs is paused)
      assert %{state: :active} = workflow!(ctx, "Parent", [subflow_step(child.id)])

      itself = create_workflow!([name: "Loop", project_id: ctx.project.id], ctx.opts)
      draft = %{"steps" => [subflow_step(itself.id)]}
      assert Called.steps(draft, ctx.site.id, itself.id) == []
    end
  end

  defp admin!(site),
    do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

  defp found(ctx, id),
    do: Called.steps(%{"steps" => [subflow_step(id)]}, ctx.site.id, nil)

  defp refused(ctx, id) do
    assert {:error, error} =
             [
               name: "Parent",
               project_id: ctx.project.id,
               draft: draft("Parent", [subflow_step(id)])
             ]
             |> create_workflow!(ctx.opts)
             |> MishkaAutomation.publish_workflow(ctx.opts)

    error |> Exception.message() |> unmarked()
  end

  test "its picker keeps the chosen workflow by name once it starts nothing", ctx do
    child = workflow!(ctx, "Child", [work_step()])
    assert {"Child", child.id} in choices(ctx, child.id)

    {:ok, archived} = MishkaAutomation.archive_workflow(child, %{reason: "Old"}, ctx.opts)
    assert [{label, _id}] = choices(ctx, archived.id)
    assert unmarked(label) == "Child (Archived)"
    assert choices(ctx, nil) == []

    gone = Ash.UUID.generate()
    assert [{"A workflow that is gone, or that you may not see", ^gone}] = choices(ctx, gone)
  end

  defp choices(ctx, id) do
    [picker | _input] =
      Typed.setup_keys(%{
        step_type: Subflow,
        settings_module: Subflow.Settings,
        settings: %{"workflow_id" => id},
        site_id: ctx.site.id,
        actor: ctx.admin
      })

    picker[:options]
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

  describe "a child never outlives its parent" do
    test "stopping the parent stops its children, all the way down the chain", ctx do
      ref = :telemetry_test.attach_event_handlers(self(), [StopChildren.stopped_event()])

      last = workflow!(ctx, "Last", [wait_step()])
      middle = workflow!(ctx, "Middle", [subflow_step(last.id)])
      first = workflow!(ctx, "First", [subflow_step(middle.id)])

      run = start_run!(%{workflow_id: first.id}, ctx.opts)
      drain()

      assert [%{state: :waiting} = mid] = runs(ctx, middle)
      assert [%{state: :waiting} = deep] = runs(ctx, last)

      {:ok, _stopped} = MishkaAutomation.cancel_run(run!(ctx, run), ctx.opts)
      drain()

      assert run!(ctx, mid).state == :cancelled
      assert run!(ctx, deep).state == :cancelled
      assert run!(ctx, deep).error =~ "The run that started it ended"

      mid_id = mid.id
      deep_id = deep.id
      assert_received {_event, ^ref, %{}, %{child_run_id: ^mid_id}}
      assert_received {_event, ^ref, %{}, %{child_run_id: ^deep_id}}
    end

    test "a parent whose wait ran out of time fails, and its child is stopped", ctx do
      child = workflow!(ctx, "Child", [wait_step()])
      parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

      run = start_run!(%{workflow_id: parent.id}, ctx.opts)
      drain()
      assert [%{state: :waiting} = started] = runs(ctx, child)

      [wait] = Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)

      wait
      |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      drain()

      assert run!(ctx, run).state == :failed
      assert step(ctx, run, "sub").error =~ "did not end before the time limit"
      assert run!(ctx, started).state == :cancelled
    end

    test "a parent that only parks stops nothing", ctx do
      child = workflow!(ctx, "Child", [wait_step()])
      parent = workflow!(ctx, "Parent", [subflow_step(child.id)])

      run = start_run!(%{workflow_id: parent.id}, ctx.opts)
      drain()

      assert run!(ctx, run).state == :waiting
      assert [%{state: :waiting}] = runs(ctx, child)
    end
  end

  test "a step inside a group's branch waits for its child too, and the branch goes on", ctx do
    child = workflow!(ctx, "Child", [work_step()])

    draft = %{
      "meta" => %{"name" => "Together"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "both", "name" => "Both", "mode" => "together"}],
      "steps" =>
        for id <- ["one", "two"] do
          child.id
          |> subflow_step(%{"which" => id})
          |> Map.merge(%{"id" => id, "group" => "both"})
        end
    }

    parent =
      published_workflow!([name: "Together", project_id: ctx.project.id, draft: draft], ctx.opts)

    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    assert run!(ctx, run).state == :succeeded
    assert ctx |> runs(child) |> Enum.map(& &1.input["which"]) |> Enum.sort() == ["one", "two"]
    assert ctx |> runs(child) |> Enum.all?(&(&1.parent_run_id == run.id))
  end

  test "a child that ends before its parent has parked still wakes it, once", ctx do
    ref = :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_wait, :ended]])

    child = workflow!(ctx, "Child", [work_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])
    run = start_run!(%{workflow_id: parent.id}, ctx.opts)

    # The parent's job walks to the step and starts the child, but has not written its park yet.
    _walked_not_parked = MishkaAutomation.Engine.Advance.run(run, ctx.admin)
    assert run!(ctx, run).state == :queued
    [started] = runs(ctx, child)

    # The child runs to its end, and its end is delivered while the parent is not parked.
    started
    |> Ash.Changeset.for_update(:advance, %{},
      actor: ctx.admin,
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.update!()

    Oban.drain_queue(queue: :automation, with_recursion: true)
    assert run!(ctx, started).state == :succeeded
    assert [%{state: :open}] = Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)
    refute_received {_event, ^ref, _measurements, %{run_id: _id}}

    # The parent's job parks it, finds the child ended, and has it woken.
    drain()

    assert run!(ctx, run).state == :succeeded
    assert %{outcome: "succeeded"} = step(ctx, run, "sub")

    run_id = run.id
    assert_received {_event, ^ref, _measurements, %{run_id: ^run_id, kind: :subflow}}
    refute_received {_event, ^ref, _measurements, %{run_id: ^run_id}}
  end

  test "a run left waiting for a child that has ended is found by the scheduler", ctx do
    child = workflow!(ctx, "Child", [wait_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])
    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    # The child ends, and what tells its parent is lost with the server.
    [started] = runs(ctx, child)
    {:ok, _stopped} = MishkaAutomation.cancel_run(started, ctx.opts)
    Oban.delete_all_jobs(Oban.Job)
    drain()
    assert run!(ctx, run).state == :waiting

    AshOban.schedule(Wait, :child_ended)
    drain()

    assert run!(ctx, run).state == :succeeded
    assert %{outcome: "failed", output: %{"state" => "cancelled"}} = step(ctx, run, "sub")
  end

  test "the scheduler leaves a wait alone whose child still runs", ctx do
    child = workflow!(ctx, "Child", [wait_step()])
    parent = workflow!(ctx, "Parent", [subflow_step(child.id)])
    run = start_run!(%{workflow_id: parent.id}, ctx.opts)
    drain()

    AshOban.schedule(Wait, :child_ended)
    drain()

    assert run!(ctx, run).state == :waiting
    assert [%{state: :open}] = Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)
  end
end
