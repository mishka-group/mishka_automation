# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowLanesTest do
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Workflow

  @draft %{
    "triggers" => [%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      },
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Approve it",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}]
  }

  setup :automation_site

  defp workflow(ctx, name, publish? \\ true) do
    draft = Map.put(@draft, "meta", %{"name" => name})

    workflow =
      create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    if publish?, do: MishkaAutomation.publish_workflow!(workflow, opts(ctx)), else: workflow
  end

  defp run(ctx, workflow, state, extra \\ %{}) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Ash.Seed.update!(run, Map.merge(%{state: state}, extra))
  end

  defp wait(ctx, run, step_id, kind) do
    Ash.Seed.seed!(MishkaAutomation.Wait, %{
      run_id: run.id,
      site_id: ctx.site.id,
      step_id: step_id,
      kind: kind
    })
  end

  defp lanes(ctx, args \\ %{}) do
    Workflow
    |> Ash.Query.for_read(:lanes, args, opts(ctx))
    |> Ash.Query.load([
      :shown_state,
      :trigger_kind,
      :step_count,
      :well_share,
      :run_count,
      latest_run: [:current_step_name],
      recent_runs: []
    ])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!()
    |> Map.new(&{&1.name, &1})
  end

  test "a workflow shows the state of its newest run, and its own when it runs nothing", ctx do
    draft = workflow(ctx, "Draft", false)
    healthy = workflow(ctx, "Healthy")
    failing = workflow(ctx, "Failing")
    waiting = workflow(ctx, "Waiting")
    running = workflow(ctx, "Running")
    timer = workflow(ctx, "Timer")
    paused = workflow(ctx, "Paused")

    run(ctx, healthy, :failed)
    run(ctx, healthy, :succeeded)
    run(ctx, failing, :succeeded)
    run(ctx, failing, :failed, %{current_step_id: "ask"})
    asking = run(ctx, waiting, :waiting, %{current_step_id: "ask", steps_done: 1})
    wait(ctx, asking, "ask", :decision)
    run(ctx, running, :queued)
    resting = run(ctx, timer, :waiting, %{current_step_id: "wait"})
    wait(ctx, resting, "wait", :timer)
    MishkaAutomation.pause_workflow!(paused, opts(ctx))

    rows = lanes(ctx)

    assert rows["Draft"].shown_state == :draft
    assert rows["Healthy"].shown_state == :healthy
    assert rows["Failing"].shown_state == :failing
    assert rows["Waiting"].shown_state == :waiting
    assert rows["Running"].shown_state == :running
    assert rows["Timer"].shown_state == :running
    assert rows["Paused"].shown_state == :paused
    assert draft.id == rows["Draft"].id

    assert rows["Failing"].latest_run.current_step_name == "Approve it"
    assert rows["Waiting"].latest_run.steps_done == 1
    assert rows["Healthy"].well_share == 0.5
    assert rows["Draft"].well_share == nil
    assert [%{state: :succeeded}, %{state: :failed}] = rows["Healthy"].recent_runs
    assert rows["Healthy"].run_count == 2
  end

  test "how it starts and its steps come from the live version, or the draft before it", ctx do
    workflow(ctx, "Live")
    workflow(ctx, "Draft", false)
    rows = lanes(ctx)

    assert rows["Live"].trigger_kind == "schedule"
    assert rows["Live"].step_count == 2
    assert rows["Draft"].trigger_kind == "schedule"
    assert rows["Draft"].step_count == 2
  end

  test "at most the last 20 runs come with a workflow", ctx do
    workflow = workflow(ctx, "Busy")
    for _ <- 1..22, do: run(ctx, workflow, :succeeded)

    assert length(lanes(ctx)["Busy"].recent_runs) == 20
  end

  test "the Board's read keeps the newest few of each column", ctx do
    for n <- 1..3, do: run(ctx, workflow(ctx, "Failing #{n}"), :failed)
    for n <- 1..2, do: workflow(ctx, "Draft #{n}", false)
    workflow(ctx, "Healthy")

    names = ctx |> lanes(%{per_state: 2}) |> Map.keys() |> Enum.sort()
    assert names == ["Draft 1", "Draft 2", "Failing 2", "Failing 3", "Healthy"]
  end

  test "a master reads every site's workflows with their runs, and a site user cannot", ctx do
    healthy = workflow(ctx, "Here")
    run(ctx, healthy, :succeeded)
    master = create_user_with_permissions!(["admin:dashboard:*"])

    other = create_site!()

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    project =
      create_project!(%{name: "Ops"}, actor: other_admin, tenant: other.id)

    create_workflow!(%{project_id: project.id, name: "There"},
      actor: other_admin,
      tenant: other.id
    )

    rows =
      Workflow
      |> Ash.Query.for_read(:master_list, %{}, actor: master)
      |> Ash.Query.filter(site_id in ^[ctx.site.id, other.id])
      |> Ash.Query.load([:shown_state, :site, latest_run: [:current_step_name]])
      |> Ash.read!()
      |> Map.new(&{&1.name, &1})

    assert rows["Here"].shown_state == :healthy
    assert rows["Here"].latest_run.state == :succeeded
    assert rows["There"].site.id == other.id

    assert {:error, _} =
             Workflow
             |> Ash.Query.for_read(:master_list, %{}, actor: ctx.admin)
             |> Ash.read()
  end
end
