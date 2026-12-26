# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LeftWaitingTest do
  @moduledoc """
  A run or a branch that waits while nothing it could wait for is open ends with its reason at the
  scheduler's next look, and one that waits rightly is left alone.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Branch, Repo, Run}

  @main %{"key" => "main", "name" => "Main"}
  @together Map.put(@main, "mode", "together")

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    %{opts: opts, project: create_project!(%{name: "Content"}, opts)}
  end

  defp workflow!(ctx, name, steps, group \\ @main) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [group],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "main"))
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  defp parked!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    assert %{state: :waiting} = reload(ctx, run)
    run
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, ctx.opts)

  defp ask,
    do: %{
      "id" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
    }

  defp delay,
    do: %{"id" => "wait", "type" => "delay", "name" => "Wait", "settings" => %{"seconds" => 3600}}

  defp child(workflow),
    do: %{
      "id" => "sub",
      "type" => "flow.subflow",
      "name" => "Run the child",
      "settings" => %{"workflow_id" => workflow.id, "input" => %{}}
    }

  # An end nobody told: the engine writes a wait's end and what goes on after it in one transaction.
  defp ends_untold!(run),
    do:
      Repo.query!("UPDATE mishka_automation_waits SET state = 'expired' WHERE run_id = $1", [
        Ecto.UUID.dump!(run.id)
      ])

  defp look! do
    for resource <- [Run, Branch], do: AshOban.schedule(resource, :left_waiting)
    drain()
  end

  for {what, group} <- [{"run", @main}, {"branch", @together}] do
    test "a #{what} left waiting for nothing ends with its reason", ctx do
      run = parked!(ctx, workflow!(ctx, "Asks", [ask()], unquote(Macro.escape(group))))
      ends_untold!(run)
      look!()

      assert %{state: :failed, error: error} = reload(ctx, run)
      assert error =~ "It waited for something that had ended already"

      assert Enum.any?(
               MishkaAutomation.run_journal!(run.id, ctx.opts),
               &(&1.kind == "run_failed")
             )
    end
  end

  test "a run that waits for a person, its time, its branches or another run is left alone",
       ctx do
    asks = workflow!(ctx, "Asks", [ask()])

    runs =
      for workflow <- [
            asks,
            workflow!(ctx, "Later", [delay()]),
            workflow!(ctx, "Both", [ask(), delay()], @together),
            workflow!(ctx, "Parent", [child(asks)])
          ],
          do: parked!(ctx, workflow)

    look!()
    for run <- runs, do: assert(%{state: :waiting} = reload(ctx, run))
  end
end
