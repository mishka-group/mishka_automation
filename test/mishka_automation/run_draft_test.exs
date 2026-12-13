# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunDraftTest do
  @moduledoc """
  A sandbox run of the draft (`draft: true`, the builder's Preview): on a published workflow it
  runs the draft's steps, not the live version's; outside the sandbox it is refused.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Run

  @draft %{
    "meta" => %{"name" => "Wait"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [%{"id" => "wait", "group" => "main", "type" => "test.work", "name" => "Wait"}]
  }

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    MishkaAutomation.Test.Work.reset()
    opts = [actor: admin, tenant: site.id]

    workflow =
      create_workflow!(
        %{name: "Wait", project_id: project.id, draft: @draft},
        opts
      )

    workflow = MishkaAutomation.publish_workflow!(workflow, %{note: "v1"}, opts)

    newer =
      put_in(@draft, ["steps"], [
        %{"id" => "wait", "group" => "main", "type" => "test.work", "name" => "Wait"},
        %{"id" => "later", "group" => "main", "type" => "test.work", "name" => "Later"}
      ])

    workflow = MishkaAutomation.save_draft!(workflow, newer, opts)

    %{opts: opts, workflow: workflow}
  end

  test "a sandbox run of the draft runs the draft's steps, not the live version's", ctx do
    run =
      start_run!(
        %{workflow_id: ctx.workflow.id, sandbox: true, draft: true},
        ctx.opts
      )

    assert is_nil(run.version_id)
    assert Enum.map(run.definition["steps"], & &1["id"]) |> Enum.member?("later")

    drain(scheduled: true)

    steps =
      MishkaAutomation.list_step_runs!(ctx.opts)
      |> Enum.filter(&(&1.run_id == run.id))
      |> Enum.map(& &1.step_id)

    assert "later" in steps
    assert %{state: :succeeded} = Ash.get!(Run, run.id, ctx.opts)
  end

  test "a run of the live version keeps to it", ctx do
    run = start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
    assert run.version_id == ctx.workflow.live_version_id
  end

  test "trying the draft outside the sandbox is refused", ctx do
    assert {:error, error} =
             MishkaAutomation.start_run(
               %{workflow_id: ctx.workflow.id, sandbox: false, draft: true},
               ctx.opts
             )

    assert Exception.message(error) =~ "Only a sandbox run tries the draft."
  end

  describe "an empty group" do
    defp gapped(pipes) do
      %{
        "meta" => %{"name" => "Gap"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "before", "name" => "Before"},
          %{"key" => "gap", "name" => "Gap"},
          %{"key" => "after", "name" => "After"},
          %{"key" => "other", "name" => "Other"}
        ],
        "steps" => [
          %{"id" => "one", "group" => "before", "type" => "test.work", "name" => "One"},
          %{"id" => "two", "group" => "after", "type" => "test.work", "name" => "Two"},
          %{"id" => "three", "group" => "other", "type" => "test.work", "name" => "Three"}
        ],
        "pipes" => pipes
      }
    end

    defp gap_workflow(ctx, pipes) do
      create_workflow!(
        %{name: "Gap", project_id: ctx.project.id, draft: gapped(pipes)},
        ctx.opts
      )
    end

    test "with one pipe in and one out is skipped: the run goes from the group before to the one after, and it publishes",
         ctx do
      workflow =
        gap_workflow(ctx, [
          %{"from" => "before", "to" => "gap"},
          %{"from" => "gap", "to" => "after"},
          %{"from" => "after", "to" => "other"}
        ])

      run = start_run!(%{workflow_id: workflow.id, sandbox: true, draft: true}, ctx.opts)
      drain(scheduled: true)

      ran =
        MishkaAutomation.list_step_runs!(ctx.opts)
        |> Enum.filter(&(&1.run_id == run.id))
        |> Enum.map(& &1.step_id)

      assert ["one", "three", "two"] == Enum.sort(ran)
      assert %{state: :succeeded} = Ash.get!(Run, run.id, ctx.opts)

      published = MishkaAutomation.publish_workflow!(workflow, %{note: "v1"}, ctx.opts)
      assert %{state: :active, live_version_id: "" <> _version} = published
    end

    test "a group holding only an inner group with a step runs that step, and publishes", ctx do
      draft = %{
        "meta" => %{"name" => "Nested"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "before", "name" => "Before"},
          %{"key" => "outer", "name" => "Outer"},
          %{"key" => "inner", "name" => "Inner", "parent" => "outer"}
        ],
        "steps" => [
          %{"id" => "one", "group" => "before", "type" => "test.work", "name" => "One"},
          %{"id" => "deep", "group" => "inner", "type" => "test.work", "name" => "Deep"}
        ],
        "pipes" => [%{"from" => "before", "to" => "outer"}]
      }

      workflow =
        create_workflow!(%{name: "Nested", project_id: ctx.project.id, draft: draft}, ctx.opts)

      run = start_run!(%{workflow_id: workflow.id, sandbox: true, draft: true}, ctx.opts)
      drain(scheduled: true)

      ran =
        MishkaAutomation.list_step_runs!(ctx.opts)
        |> Enum.filter(&(&1.run_id == run.id))
        |> Enum.map(& &1.step_id)

      assert "deep" in ran and "one" in ran
      assert %{state: :succeeded} = Ash.get!(Run, run.id, ctx.opts)

      assert %{state: :active} =
               MishkaAutomation.publish_workflow!(workflow, %{note: "v1"}, ctx.opts)
    end

    test "where pipes split is refused when it publishes", ctx do
      workflow =
        gap_workflow(ctx, [
          %{"from" => "before", "to" => "gap"},
          %{"from" => "gap", "to" => "after"},
          %{"from" => "gap", "to" => "other"}
        ])

      assert {:error, error} =
               MishkaAutomation.publish_workflow(workflow, %{note: "v1"}, ctx.opts)

      assert unmarked(Exception.message(error)) =~ "Group Gap has no steps yet."
    end
  end
end
