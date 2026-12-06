# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.SlicesTest do
  # The app config and a global event are changed.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Repo
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    on_exit(fn -> Application.delete_env(:mishka_automation, :engine) end)
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Slices"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp start!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Slices"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        Map.merge(
          %{"id" => "import", "group" => "main", "type" => "test.slices", "name" => "Import"},
          step
        )
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
  end

  defp step_run(ctx, run),
    do: ctx |> opts() |> MishkaAutomation.list_step_runs!() |> Enum.find(&(&1.run_id == run.id))

  test "a step of five checkpointed calls over several jobs runs each call once", ctx do
    Application.put_env(:mishka_automation, :engine, slice_seconds: 0)

    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_piece, :sliced]])

    run = start!(ctx, %{})
    drain()

    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :succeeded
    assert run.steps_done == 1
    assert run.data["steps"]["import"]["output"] == %{"offset" => 4}

    for offset <- 0..4, do: assert(Work.effects()["#{run.id}:import:1:o#{offset}"] == 1)
    assert %{slices: 4, checkpoint: %{"offset" => 4}} = step_run(ctx, run)
    run_id = run.id

    assert_received {[:mishka_cms, :automation_piece, :sliced], ^ref, %{slice: 1},
                     %{run_id: ^run_id}}

    assert_received {[:mishka_cms, :automation_piece, :sliced], ^ref, %{slice: 4},
                     %{run_id: ^run_id}}
  end

  test "a step's time limit counts all its calls", ctx do
    Application.put_env(:mishka_automation, :engine, slice_seconds: 0)
    run = start!(ctx, %{"timeout_seconds" => 5, "retry" => %{"max_attempts" => 1}})
    Oban.drain_queue(queue: :automation)

    # one call ran and the job yielded; the calls so far are said to have taken ten seconds
    Repo.query!("UPDATE mishka_automation_step_runs SET run_ms = 10000 WHERE run_id = $1", [
      Ecto.UUID.dump!(run.id)
    ])

    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :failed
    assert run.error =~ "time limit"
    assert Work.effects()["#{run.id}:import:1:o1"] == nil
  end

  test "a crash between two calls, after one ran and before its checkpoint was kept, replays no call",
       ctx do
    Application.put_env(:mishka_automation, :engine, slice_seconds: 0)
    run = start!(ctx, %{})

    # the first job makes call 0 and keeps its checkpoint; the second makes call 1 and keeps it
    Oban.drain_queue(queue: :automation)
    Oban.drain_queue(queue: :automation)
    assert %{slices: 2} = step_run(ctx, run)

    # the job died after call 1 ran and before its checkpoint was written: the row says one call
    Repo.query!(
      "UPDATE mishka_automation_step_runs SET slices = 1, checkpoint = '{\"offset\": 1}' WHERE run_id = $1",
      [Ecto.UUID.dump!(run.id)]
    )

    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :succeeded

    # call 1 was read back from its Durable execution, not made again
    for offset <- 0..4, do: assert(Work.effects()["#{run.id}:import:1:o#{offset}"] == 1)
  end
end
