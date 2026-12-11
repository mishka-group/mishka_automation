# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.DurableCleanupTest do
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.DurableCleanup
  alias MishkaAutomation.{Repo, Run}

  setup :automation_site

  # a step type with an effect, so each piece keeps a Durable record (a harmless one keeps none)
  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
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
      watch_telemetry([[:mishka_cms, :automation_durable, :deleted]])

    check = %{
      "id" => "check",
      "group" => "main",
      "type" => "test.work",
      "name" => "Check",
      "retry" => %{"max_attempts" => 1}
    }

    draft = %{
      "meta" => %{"name" => "Cleanup"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [check]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts)

    # the instance writes its namespace once, the first time it starts
    :ok = MishkaAutomation.Engine.ensure_started()
    before = records()
    run = start_run!(%{workflow_id: workflow.id}, opts)
    drain()
    assert MishkaAutomation.get_run!(run.id, opts).state == :succeeded
    assert records() > before

    AshOban.Test.schedule_and_run_triggers({Run, :forget_pieces}, with_recursion: true)

    assert records() == before
    assert MishkaAutomation.get_run!(run.id, opts).pieces_forgotten_at
    run_id = run.id

    assert_received {[:mishka_cms, :automation_durable, :deleted], ^ref, %{pieces: 1, failed: 0},
                     %{run_id: ^run_id}}
  end

  test "a run of steps that are harmless to repeat has no Durable record to delete", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    ref = watch_telemetry([[:mishka_cms, :automation_durable, :deleted]])

    draft = %{
      "meta" => %{"name" => "Pure"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "note",
          "group" => "main",
          "type" => "flow.log",
          "name" => "Note",
          "settings" => %{"message" => "hi"}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
    :ok = MishkaAutomation.Engine.ensure_started()
    before = records()
    run = start_run!(%{workflow_id: workflow.id}, opts)
    drain()
    assert records() == before

    AshOban.Test.schedule_and_run_triggers({Run, :forget_pieces}, with_recursion: true)
    run_id = run.id

    assert_received {[:mishka_cms, :automation_durable, :deleted], ^ref, %{pieces: 0, failed: 0},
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
      "triggers" => [%{"type" => "manual"}],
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
      |> published_workflow!(opts)

    :ok = MishkaAutomation.Engine.ensure_started()
    before = records()
    run = start_run!(%{workflow_id: workflow.id, input: %{"items" => [1]}}, opts)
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
      step: %{"id" => "late", "type" => "test.work"},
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
        type: "test.work",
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
end
