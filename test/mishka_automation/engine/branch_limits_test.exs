# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BranchLimitsTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query

  alias MishkaAutomation.Repo
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Test.Work

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    Work.reset()
  end

  setup :automation_site

  defp work(id),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => "each",
      "retry" => %{"max_attempts" => 1}
    }

  defp run!(ctx, rules, limits, items) do
    draft = %{
      "meta" => %{"name" => "Limits"},
      "triggers" => [%{"type" => "manual"}],
      "limits" => limits,
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => rules |> Map.put("items", "input.items") |> Map.put("lane", "item")
        }
      ],
      "steps" => [work("get"), work("save")]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

    run =
      start_run!(
        %{workflow_id: workflow.id, input: %{"items" => items}},
        opts(ctx)
      )

    Oban.drain_queue(queue: :automation_runs)
    run
  end

  defp states(ctx, run) do
    ctx
    |> opts()
    |> MishkaAutomation.list_branches!()
    |> Enum.filter(&(&1.run_id == run.id))
    |> Enum.frequencies_by(& &1.state)
  end

  defp queued_branch_jobs,
    do:
      Repo.aggregate(
        from(j in Oban.Job, where: j.queue == "automation_branches" and j.state == "available"),
        :count
      )

  test "25 items with a window of 3: three jobs are queued, the rest wait, and each end starts the next",
       ctx do
    run = run!(ctx, %{"max_parallel" => 3}, %{}, Enum.to_list(1..25))

    assert states(ctx, run) == %{ready: 3, pending: 22}
    assert queued_branch_jobs() == 3

    Oban.drain_queue(queue: :automation_branches, with_recursion: false)
    assert %{succeeded: 3, ready: 3, pending: 19} = states(ctx, run)
    assert queued_branch_jobs() == 3

    drain()
    assert states(ctx, run) == %{succeeded: 25}
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
  end

  test "a site's lowered items limit holds a workflow published under the old one", ctx do
    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _saved} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"loop_items" => 10})

    draft = %{
      "meta" => %{"name" => "Lowered"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items", "lane" => "item"}
        }
      ],
      "steps" => [work("get")]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

    {:ok, _saved} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"loop_items" => 3})

    run =
      start_run!(
        %{workflow_id: workflow.id, input: %{"items" => [1, 2, 3, 4]}},
        opts(ctx)
      )

    Oban.drain_queue(queue: :automation_runs)
    run = MishkaAutomation.get_run!(run.id, opts(ctx))

    assert run.state == :failed
    assert run.error =~ "4 items, more than the limit of 3"
    assert states(ctx, run) == %{}
  end

  test "a list of 1,000 items, the items limit, goes through whatever its step runs come to",
       ctx do
    run = run!(ctx, %{"max_parallel" => 3}, %{}, Enum.to_list(1..1_000))

    assert %{state: :waiting, error: nil} = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert states(ctx, run) == %{ready: 3, pending: 997}
  end

  for {name, rules, limits, items, sentence} <- [
        {"a list over max_items", %{"max_items" => 3}, %{}, [1, 2, 3, 4], "4 items"},
        {"a step budget over max_steps", %{}, %{"max_steps" => 5}, [1, 2, 3], "step runs"},
        {"a run over max_branches", %{}, %{"max_branches" => 2}, [1, 2, 3], "branches"}
      ] do
    test "#{name} fails at the fan-out with its sentence and makes no row", ctx do
      run = run!(ctx, unquote(Macro.escape(rules)), unquote(Macro.escape(limits)), unquote(items))
      run = MishkaAutomation.get_run!(run.id, opts(ctx))

      assert run.state == :failed
      assert run.error =~ unquote(sentence)
      assert states(ctx, run) == %{}
      assert Work.effects() == %{}
    end
  end
end
