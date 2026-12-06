# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ChunksTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Chunks"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp work(id, attempts),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => "each",
      "retry" => %{"max_attempts" => attempts}
    }

  defp run!(ctx, rules, steps, items) do
    draft = %{
      "meta" => %{"name" => "Chunks"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => Map.put(rules, "items", "input.items")
        }
      ],
      "steps" => steps
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"items" => items}},
        opts(ctx)
      )

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp branches(ctx, run),
    do: ctx |> opts() |> MishkaAutomation.list_branches!() |> Enum.filter(&(&1.run_id == run.id))

  defp merged(ctx, run),
    do: Data.merged(run.data["steps"]["each__join"]["output"]["$branches"], opts(ctx))

  test "the journal gets one line per step of a chunk, never one per item", ctx do
    run = run!(ctx, %{}, [work("get", 1), work("save", 1)], Enum.to_list(1..120))

    lines =
      run.id
      |> MishkaAutomation.run_journal!(opts(ctx))
      |> Enum.filter(&(&1.kind == "chunk_step"))

    assert length(lines) == 6
    assert Enum.sum_by(lines, & &1.meta["items"]) == 240
  end

  test "a body that cannot wait runs in chunks of 50: one branch and one Durable map per step each",
       ctx do
    ref = :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_chunk, :step]])
    run = run!(ctx, %{}, [work("get", 1), work("save", 1)], Enum.to_list(1..120))

    assert run.state == :succeeded
    assert run.steps_done == 1 + 240 + 1

    assert ctx |> branches(run) |> Enum.map(&{&1.key, &1.chunk}) |> Enum.sort() == [
             {"c0", true},
             {"c1", true},
             {"c2", true}
           ]

    entries = merged(ctx, run)
    assert length(entries) == 120
    assert Enum.all?(entries, &(&1["status"] == "ok"))
    assert Enum.at(entries, 119)["output"]["item"] == 120
    assert Work.effects()["#{run.id}:g1:c2:119:save:1"] == 1
    assert map_size(Work.effects()) == 240

    run_id = run.id

    assert_received {[:mishka_cms, :automation_chunk, :step], ^ref, %{items: 50},
                     %{run_id: ^run_id}}
  end

  test "carry on hands a failed item on, in its place", ctx do
    items = [1, %{"fail" => true}, 3]
    run = run!(ctx, %{"on_failure" => "continue"}, [work("get", 1)], items)

    assert run.state == :succeeded
    assert Enum.map(merged(ctx, run), & &1["status"]) == ["ok", "failed", "ok"]
  end

  test "under stop a failed item fails the group", ctx do
    run = run!(ctx, %{}, [work("get", 1)], [1, %{"fail" => true}])
    assert run.state == :failed
  end

  test "a body with retries runs one branch per item", ctx do
    run = run!(ctx, %{}, [work("get", 3)], [1, 2, 3])
    assert run.state == :succeeded
    assert ctx |> branches(run) |> Enum.map(& &1.chunk) == [false, false, false]
  end
end
