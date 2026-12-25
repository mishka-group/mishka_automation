# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.BudgetStartTest do
  @moduledoc """
  A run whose budget is spent is not started (#272): a manual start answers the budget's sentence
  and a trigger's skip keeps it, for the workflow's, its project's, the site's and the starter's
  own budget. A workflow under its budgets starts with one query more; one with no AI step and a
  sandbox run read no budget and start. A refused start tells the budget's people, once a period.
  """
  # The site's settings and the triggers' jobs are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.{Repo, Signal, Trigger}
  alias MishkaAutomation.Spend.Told
  alias MishkaCmsCore.Notify.Notification

  require Ash.Query

  @held "Held: this workflow's budget of the month is spent."

  setup :automation_site

  setup ctx do
    %{workflow: workflow!(ctx, "ai.generate", %{"prompt" => "Two words for hello."})}
  end

  defp workflow!(ctx, type, settings, trigger \\ %{"type" => "manual"}) do
    draft = %{
      "meta" => %{"name" => "Digest"},
      "triggers" => [trigger],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "g",
          "type" => type,
          "name" => "Write",
          "settings" => settings
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp start(ctx, workflow, attrs \\ %{}),
    do: attrs |> Map.put(:workflow_id, workflow.id) |> MishkaAutomation.start_run(opts(ctx))

  defp message({:error, %Ash.Error.Invalid{errors: errors}}),
    do: Enum.map_join(errors, " ", &Exception.message/1)

  defp spent!(ctx, budget, usage) do
    usage!(ctx.site, Keyword.put(usage, :cost, "5.00"))
    budget!(ctx.site, Keyword.put(budget, :cap, 5))
  end

  # The tasks that tell are over.
  defp quiet_tasks do
    for pid <- Task.Supervisor.children(MishkaCmsCore.Runtime.TaskSupervisor) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, _pid, _why}
    end

    :ok
  end

  test "a manual start of a workflow whose budget is spent is refused with its sentence", ctx do
    id = ctx.workflow.id
    budget = spent!(ctx, [scope: :workflow, scope_id: id], workflow_id: id)

    assert message(start(ctx, ctx.workflow)) =~ @held
    assert MishkaAutomation.list_runs!(opts(ctx)) == []

    budget
    |> Ash.Changeset.for_update(:change, %{cap: 6}, opts(ctx))
    |> Ash.update!()

    assert {:ok, _run} = start(ctx, ctx.workflow)
  end

  test "its project's, the site's and the starter's own budget hold it too", ctx do
    project = ctx.workflow.project_id

    for {budget, usage, said} <- [
          {[scope: :project, scope_id: project], [project_id: project],
           "this project's budget of the month"},
          {[period: :day], [], "the site's budget of the day"},
          {[scope: :person, scope_id: ctx.admin.id], [person_id: ctx.admin.id],
           "this person's budget of the month"}
        ] do
      budget = spent!(ctx, budget, usage)
      assert message(start(ctx, ctx.workflow)) =~ "Held: #{said} is spent."

      budget
      |> Ash.Changeset.for_update(:change, %{cap: 100}, opts(ctx))
      |> Ash.update!()
    end
  end

  test "a person's budget of 0 lets them start only what costs nothing, and tells nobody", ctx do
    ref = watch_telemetry([Told.event(:held)])
    budget!(ctx.site, scope: :person, scope_id: ctx.admin.id, cap: 0)

    assert message(start(ctx, ctx.workflow)) =~
             "Held: this person's budget of the month is 0, so nothing that costs may run."

    log = workflow!(ctx, "flow.log", %{"message" => "No model here."})
    assert {:ok, _run} = start(ctx, log)
    :ok = quiet_tasks()
    refute_received {[:mishka_cms, :automation_budget, :held], ^ref, _, _}
  end

  test "a schedule of a held workflow starts nothing, and its signal says why", ctx do
    workflow =
      workflow!(ctx, "ai.generate", %{"prompt" => "Hello."}, %{
        "type" => "schedule",
        "settings" => %{"cron" => "* * * * *"}
      })

    spent!(ctx, [scope: :workflow, scope_id: workflow.id], workflow_id: workflow.id)
    [row] = MishkaAutomation.list_triggers!(workflow.id, opts(ctx))

    row
    |> Ash.Changeset.for_update(:fired, %{next_at: DateTime.add(DateTime.utc_now(), -5)},
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.update!()

    AshOban.Test.schedule_and_run_triggers({Trigger, :tick})

    assert MishkaAutomation.list_runs!(opts(ctx)) == []
    assert [signal] = Ash.read!(Signal, tenant: ctx.site.id, authorize?: false)
    assert signal.outcome == :failed
    assert signal.note =~ @held
  end

  test "a refused start tells the budget's people, once a period", ctx do
    id = ctx.workflow.id
    budget = spent!(ctx, [scope: :workflow, scope_id: id, actor: ctx.admin], workflow_id: id)

    # As a budget held since before anybody was told: spent, with no mark and no notice.
    Repo.update_all("mishka_automation_budgets", set: [held_told_for: nil])

    Notification
    |> Ash.Query.filter(type == "automation:budget:held")
    |> Ash.bulk_destroy!(:destroy, %{}, tenant: ctx.site.id, authorize?: false)

    ref = watch_telemetry([Told.event(:held)])
    budget_id = budget.id

    assert message(start(ctx, ctx.workflow)) =~ @held
    assert_receive {[:mishka_cms, :automation_budget, :held], ^ref, _, %{budget_id: ^budget_id}}
    :ok = quiet_tasks()

    assert message(start(ctx, ctx.workflow)) =~ @held
    :ok = quiet_tasks()
    refute_received {[:mishka_cms, :automation_budget, :held], ^ref, _, _}

    assert [_once] =
             Notification
             |> Ash.Query.filter(user_id == ^ctx.admin.id and type == "automation:budget:held")
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "another site's spent budget holds nothing here", ctx do
    other = automation_site(%{})
    usage!(other.site, cost: "9.00")
    budget!(other.site, cap: 5)
    assert {:ok, _run} = start(ctx, ctx.workflow)
  end

  test "one query more for a workflow under its budgets, none with no AI step or in the sandbox",
       ctx do
    budget!(ctx.site, cap: 100)
    budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 50)
    log = workflow!(ctx, "flow.log", %{"message" => "No model here."})

    asked = fn workflow, attrs ->
      {{:ok, _run}, tables} = queries(fn -> start(ctx, workflow, attrs) end)
      Enum.count(tables, &(&1 == "mishka_automation_budgets"))
    end

    assert asked.(ctx.workflow, %{}) == 1
    assert asked.(ctx.workflow, %{sandbox: true}) == 0
    assert asked.(log, %{}) == 0

    usage!(ctx.site, cost: "100.00")
    assert {:ok, _run} = start(ctx, log)
    assert {:ok, _run} = start(ctx, ctx.workflow, %{sandbox: true})
    assert message(start(ctx, ctx.workflow)) =~ "Held: the site's budget of the month is spent."
  end
end
