# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunDraftTest do
  @moduledoc """
  A sandbox run of the draft (`draft: true`, the builder's Preview): on a published workflow it
  runs the draft's steps, not the live version's; outside the sandbox it is refused.
  """
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Run
  alias MishkaAutomation.Test.Engine

  @draft %{
    "meta" => %{"name" => "Wait"},
    "trigger" => %{"type" => "manual"},
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [%{"id" => "wait", "group" => "main", "type" => "test.work", "name" => "Wait"}]
  }

  setup do
    :ok =
      MishkaCmsCore.Test.Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    MishkaAutomation.Test.Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    opts = [actor: admin, tenant: site.id]

    workflow =
      MishkaAutomation.create_workflow!(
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
      MishkaAutomation.start_run!(
        %{workflow_id: ctx.workflow.id, sandbox: true, draft: true},
        ctx.opts
      )

    assert is_nil(run.version_id)
    assert Enum.map(run.definition["steps"], & &1["id"]) |> Enum.member?("later")

    Engine.drain(scheduled: true)

    steps =
      MishkaAutomation.list_step_runs!(ctx.opts)
      |> Enum.filter(&(&1.run_id == run.id))
      |> Enum.map(& &1.step_id)

    assert "later" in steps
    assert %{state: :succeeded} = Ash.get!(Run, run.id, ctx.opts)
  end

  test "a run of the live version keeps to it", ctx do
    run = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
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
end
