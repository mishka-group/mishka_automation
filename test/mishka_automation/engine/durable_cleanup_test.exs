# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.DurableCleanupTest do
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Engine.DurableCleanup
  alias MishkaAutomation.{Repo, Run}

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Cleanup"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp records do
    %{rows: [[count]]} = Repo.query!("SELECT count(*) FROM mishka_automation_durable_records")
    count
  end

  test "the Jido internals it calls are still there, with their arity" do
    for {module, function, arity} <- DurableCleanup.internals() do
      assert Code.ensure_loaded?(module)

      assert function_exported?(module, function, arity),
             "#{inspect(module)}.#{function}/#{arity} is gone: swap DurableCleanup to Jido's public delete"
    end
  end

  test "an ended run's Durable records are deleted once, by the scheduler", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_durable, :deleted]])

    check = %{
      "id" => "check",
      "group" => "main",
      "type" => "condition",
      "name" => "Check",
      "settings" => %{"rules" => [%{"path" => "input.go", "op" => "empty"}]}
    }

    draft = %{
      "meta" => %{"name" => "Cleanup"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [check]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts)
      |> MishkaAutomation.publish_workflow!(opts)

    # the instance writes its namespace once, the first time it starts
    :ok = MishkaAutomation.Engine.ensure_started()
    before = records()
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts)
    Oban.drain_queue(queue: :automation, with_recursion: true)
    assert MishkaAutomation.get_run!(run.id, opts).state == :succeeded
    assert records() > before

    AshOban.Test.schedule_and_run_triggers({Run, :forget_pieces}, with_recursion: true)

    assert records() == before
    assert MishkaAutomation.get_run!(run.id, opts).pieces_forgotten_at
    run_id = run.id

    assert_received {[:mishka_cms, :automation_durable, :deleted], ^ref, %{pieces: 1, failed: 0},
                     %{run_id: ^run_id}}
  end

  test "a piece that ends after a cancelled run's records were deleted has its own deleted too",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    approval = %{
      "id" => "ask",
      "group" => "each",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
    }

    draft = %{
      "meta" => %{"name" => "Late"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items"}
        }
      ],
      "steps" => [approval]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts)
      |> MishkaAutomation.publish_workflow!(opts)

    :ok = MishkaAutomation.Engine.ensure_started()
    before = records()
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: %{"items" => [1]}}, opts)
    drain()
    {:ok, run} = MishkaAutomation.cancel_run(MishkaAutomation.get_run!(run.id, opts), opts)
    drain()
    AshOban.Test.schedule_and_run_triggers({Run, :forget_pieces}, with_recursion: true)
    assert records() == before

    # a piece of the run that was in flight writes its records after the delete
    [branch] = MishkaAutomation.list_branches!(opts) |> Enum.filter(&(&1.run_id == run.id))

    piece = %{
      run_id: run.id,
      scope: branch.scope,
      step: %{
        "id" => "late",
        "type" => "condition",
        "settings" => %{"rules" => [%{"path" => "input.x", "op" => "empty"}]}
      },
      visit: 1,
      attempt: 1,
      data: %{}
    }

    {:done, _} = MishkaAutomation.Engine.Piece.run(piece)
    assert records() > before

    MishkaAutomation.StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: run.id,
        branch_id: branch.id,
        step_id: "late",
        type: "condition",
        visit: 1,
        attempt: 1,
        key: "late",
        execution_id: MishkaAutomation.Engine.Piece.execution_id(piece)
      },
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.create!()

    # its job then finds the run ended and asks for the delete once more
    assert :skipped = MishkaAutomation.Engine.Branches.advance(branch, ctx.admin)
    drain()
    assert records() == before
  end

  defp drain, do: MishkaAutomation.Test.Engine.drain()
end
