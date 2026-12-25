# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.GroupBudgetTest do
  @moduledoc """
  "Budget for the group" (#33): what the steps of a group may cost in one run. A call that could pass
  it is stopped before the provider is asked, the budgets of the workflow still count everything, and
  what a retry, a For each's items, an inner group and a run that goes on after a crash spent before
  counts. A run whose workflow has no such budget asks the database nothing more.
  """
  # The engine runs, and the provider's stand-in is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.AI.Call.Request
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.AI.{Models, Step}
  alias MishkaAutomation.{Run, Usage}
  alias MishkaAutomation.Spend.{Gate, InFlight}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.Draft

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      prices: %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "10000"}}
    )

    %{stand_in: stand_in}
  end

  # A step that asks the model once, for $0.20: 20 tokens out at $10,000 a million.
  defp ask(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "ai.generate",
      "name" => "Ask " <> id,
      "retry" => %{"max_attempts" => 1},
      "settings" => %{"prompt" => "Two words for hello.", "max_tokens" => 20}
    }

  defp group(key, name, fields \\ %{}), do: Map.merge(%{"key" => key, "name" => name}, fields)

  defp draft(groups, steps, pipes \\ []),
    do: %{
      "meta" => %{"name" => "Newsletter"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

  defp answers(ctx, count),
    do:
      for(
        _call <- 1..count,
        do: AI.expect_call(ctx.stand_in, {:text, "Hi", usage: %{in: 10, out: 20}})
      )

  defp start!(ctx, draft) do
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
  end

  defp run!(ctx, draft) do
    run = start!(ctx, draft)
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp asked(%{port: port} = stand_in) do
    receive do
      {:ai_stand_in, ^port, _seen} -> 1 + asked(stand_in)
    after
      0 -> 0
    end
  end

  # What the run's own rows say was spent, and on which groups.
  defp usages(ctx, run) do
    Usage
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.filter(&(&1.run_id == run.id))
  end

  # What the last try of a step of the run failed with.
  defp stopped(ctx, run),
    do:
      run
      |> step_runs(opts(ctx))
      |> Enum.filter(&(&1.state == :failed and &1.type == "ai.generate"))
      |> List.last()
      |> then(&unmarked(&1.error))

  defp spent(ctx, run),
    do: ctx |> usages(run) |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.cost, &2))

  describe "what a version keeps" do
    test "each step carries the budgets of the groups around it, the nearest first" do
      groups = [
        group("outer", "Outer", %{"budget" => 2}),
        group("inner", "Inner", %{"parent" => "outer", "budget" => 0.6}),
        group("free", "Free")
      ]

      steps = [ask("a", "outer"), ask("b", "inner"), ask("c", "free")]
      draft = draft(groups, steps, [%{"from" => "outer", "to" => "free"}])

      {:ok, compiled} = Draft.compile(draft)
      kept = Map.new(compiled["steps"], &{&1["id"], &1["group_budgets"]})
      outer = %{"group" => "outer", "name" => "Outer", "cap" => 2}

      assert kept["a"] == [outer]
      assert kept["b"] == [%{"group" => "inner", "name" => "Inner", "cap" => 0.6}, outer]
      assert kept["c"] == nil
    end

    test "the draft given back holds the groups' budgets, and not what was written from them" do
      groups = [group("write", "Write", %{"budget" => 0.6})]
      {:ok, definition} = Draft.definition(draft(groups, [ask("a", "write")]))

      back = Draft.of(definition)
      assert [%{"budget" => 0.6}] = back["groups"]
      refute Enum.any?(back["steps"], &Map.has_key?(&1, "group_budgets"))

      raised = Map.put(back, "groups", [group("write", "Write", %{"budget" => 5})])
      {:ok, compiled} = Draft.compile(raised)
      assert [%{"group_budgets" => [%{"cap" => 5}]}] = compiled["steps"]
    end

    test "a budget below 0 is refused, 0 is one and empty is none" do
      of =
        &Draft.compile(draft([group("write", "Write", %{"budget" => &1})], [ask("a", "write")]))

      assert {:error, _refused} = of.(-1)
      assert {:ok, %{"steps" => [%{"group_budgets" => [%{"cap" => 0}]}]}} = of.(0)
      assert {:ok, %{"steps" => [step]}} = of.(nil)
      assert step["group_budgets"] == nil
    end
  end

  describe "a run" do
    test "stops at the group's budget before the call, and the workflow's budget counts everything",
         ctx do
      answers(ctx, 6)
      ref = watch_telemetry([BudgetGate.checked_event()])

      draft =
        draft(
          [group("read", "Read"), group("write", "Write", %{"budget" => 0.6})],
          [ask("read", "read") | Enum.map(~w(a b c d), &ask(&1, "write"))],
          [%{"from" => "read", "to" => "write"}]
        )

      run = run!(ctx, draft)

      assert run.state == :failed
      assert asked(ctx.stand_in) == 4

      assert unmarked(run.error) =~
               ~s(Stopped: the budget for the group "Write" is reached. One run may spend $0.60 at most in it)

      assert_spent(ctx.site, {:workflow, run.workflow_id}, :month, "0.80")
      groups = ctx |> usages(run) |> Enum.map(& &1.groups) |> Enum.sort()
      assert groups == [[], ["write"], ["write"], ["write"]]

      assert_received {_event, ^ref, _measured, %{decision: :per_group, group: "write"}}
    end

    test "an inner group's calls count against the group around it", ctx do
      answers(ctx, 6)

      groups = [
        group("outer", "Outer", %{"budget" => 0.4}),
        group("inner", "Inner", %{"parent" => "outer", "budget" => 1})
      ]

      run = run!(ctx, draft(groups, [ask("a", "outer") | Enum.map(~w(b c), &ask(&1, "inner"))]))

      assert run.state == :failed
      assert asked(ctx.stand_in) == 2
      assert unmarked(run.error) =~ ~s(the budget for the group "Outer")
    end

    test "0 lets nothing that costs run in the group, and empty is no limit", ctx do
      answers(ctx, 2)
      nothing = run!(ctx, draft([group("w", "Write", %{"budget" => 0})], [ask("a", "w")]))

      assert nothing.state == :failed
      assert asked(ctx.stand_in) == 0

      assert unmarked(nothing.error) =~
               ~s(Stopped: the budget for the group "Write" is 0, so nothing that costs may run in it.)

      free = run!(ctx, draft([group("w", "Write")], [ask("a", "w"), ask("b", "w")]))
      assert free.state == :succeeded
      assert asked(ctx.stand_in) == 2
    end

    test "one call that could cost more than the whole budget says both amounts", ctx do
      run = run!(ctx, draft([group("w", "Write", %{"budget" => 0.1})], [ask("a", "w")]))

      assert run.state == :failed
      assert asked(ctx.stand_in) == 0

      assert unmarked(run.error) =~
               ~s|Stopped: this call could cost $0.20, more than the budget for the group "Write" holds in all ($0.10)|
    end

    test "a retry of the group counts what the first try spent, and is not tried a third time",
         ctx do
      answers(ctx, 1)
      AI.expect_call(ctx.stand_in, {:status, 400})
      answers(ctx, 4)

      retried =
        group("w", "Write", %{
          "budget" => 0.5,
          "rules" => %{"retry" => %{"times" => 1, "then" => "fail"}}
        })

      run = run!(ctx, draft([retried], [ask("a", "w"), ask("b", "w")]))

      assert run.state == :failed
      assert asked(ctx.stand_in) == 3
      assert Decimal.equal?(spent(ctx, run), "0.40")
      assert stopped(ctx, run) =~ ~s(the budget for the group "Write" is reached)
    end

    test "a run that goes on after its job was killed counts what it spent before", ctx do
      answers(ctx, 4)
      steps = Enum.map(~w(a b c), &ask(&1, "w"))
      run = start!(ctx, draft([group("w", "Write", %{"budget" => 0.4})], steps))

      crash_after_step(run, ctx.admin)
      drain()
      run = Ash.get!(Run, run.id, opts(ctx))

      assert run.state == :failed
      assert asked(ctx.stand_in) == 2
      assert Decimal.equal?(spent(ctx, run), "0.40")
    end

    test "each run has the whole budget", ctx do
      answers(ctx, 4)
      draft = draft([group("w", "Write", %{"budget" => 0.4})], [ask("a", "w"), ask("b", "w")])
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

      for _run <- 1..2 do
        run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
        drain()
        assert Ash.get!(Run, run.id, opts(ctx)).state == :succeeded
      end
    end

    test "the items of a For each count together", ctx do
      answers(ctx, 6)

      each =
        group("w", "Write", %{
          "mode" => "for_each",
          "budget" => 0.6,
          "rules" => %{"times" => 5, "max_parallel" => 5}
        })

      run = run!(ctx, draft([each], [ask("a", "w")]))

      assert run.state == :failed
      assert asked(ctx.stand_in) == 3
      assert Decimal.equal?(spent(ctx, run), "0.60")
    end

    test "a trial of an eval suite is held by no group's budget" do
      settings = %{job: "default", model_id: nil, max_tokens: 20, effort: "low", skills: []}
      budgets = [%{"group" => "w", "name" => "Write", "cap" => 0.6}]

      context = %{site_id: nil, origin: nil, group_budgets: budgets}
      extra = [messages: [%{role: "user", content: "Hi"}]]

      assert Step.request(settings, %{}, context, "", extra).group_budgets == budgets

      trial = Map.put(context, :trial, Ecto.UUID.generate())
      assert Step.request(settings, %{}, trial, "", extra).group_budgets == []
    end
  end

  describe "the most one run may spend (max_cost)" do
    defp limited(groups, steps, cost),
      do:
        groups
        |> draft(steps, [%{"from" => "w", "to" => "x"}])
        |> Map.put("limits", %{"max_cost" => cost})

    test "holds every group of the run together, beside a group's own", ctx do
      answers(ctx, 4)
      groups = [group("w", "Write", %{"budget" => 1}), group("x", "Check")]
      steps = [ask("a", "w"), ask("b", "w"), ask("c", "x"), ask("d", "x")]
      run = run!(ctx, limited(groups, steps, 0.6))

      assert run.state == :failed
      assert asked(ctx.stand_in) == 3
      assert Decimal.equal?(spent(ctx, run), "0.60")

      assert unmarked(run.error) =~
               "Stopped: the budget for one run of this workflow is reached. One run may spend $0.60 at most"
    end

    test "counts what a run spent before its job was killed", ctx do
      answers(ctx, 4)
      steps = [ask("a", "w"), ask("b", "w"), ask("c", "x")]
      run = start!(ctx, limited([group("w", "Write"), group("x", "Check")], steps, 0.4))
      crash_after_step(run, ctx.admin)
      drain()

      assert Ash.get!(Run, run.id, opts(ctx)).state == :failed
      assert asked(ctx.stand_in) == 2
    end

    test "0 lets nothing that costs run, and empty is no limit", ctx do
      answers(ctx, 2)
      groups = [group("w", "Write"), group("x", "Check")]
      steps = [ask("a", "w"), ask("b", "x")]

      nothing = run!(ctx, limited(groups, steps, 0))
      assert asked(ctx.stand_in) == 0

      assert unmarked(nothing.error) =~
               "the budget for one run of this workflow is 0, so nothing that costs may run in it."

      assert run!(ctx, limited(groups, steps, nil)).state == :succeeded
    end
  end

  describe "the gate" do
    defp given(ctx, attrs) do
      {:ok, chosen} = Models.for_job(ctx.site.id, "default")

      {:ok, request} =
        %{
          site_id: ctx.site.id,
          job: "default",
          messages: [%{role: "user", content: "Two words for hello."}],
          max_tokens: 20,
          run_id: Ecto.UUID.generate()
        }
        |> Map.merge(attrs)
        |> Request.builder()

      %{
        request: request,
        site_id: ctx.site.id,
        job: "default",
        provider: chosen.provider,
        model: chosen.model,
        fallback: chosen.fallback,
        fall_back: nil,
        stop: nil
      }
    end

    defp tables(fun) do
      {result, sources} = queries(fun)
      {result, Enum.reject(sources, &is_nil/1)}
    end

    test "asks nothing more for a call with no budget of a group, and two reads for one with it",
         ctx do
      none = given(ctx, %{})

      assert {{:reply, ^none}, ["mishka_automation_budgets"]} =
               tables(fn -> BudgetGate.call(none) end)

      held =
        given(ctx, %{group_budgets: [%{"group" => "w", "name" => "Write", "cap" => 0.6}]})

      assert {{:reply, ^held}, tables} = tables(fn -> BudgetGate.call(held) end)

      assert tables == [
               "mishka_automation_budgets",
               "mishka_automation_spend_holds",
               "mishka_automation_usages",
               "mishka_automation_spend_holds"
             ]

      assert [%{groups: ["w"]}] = InFlight.held(ctx.site.id)
      InFlight.release()
    end

    test "says a refusal the step is not tried again for", ctx do
      budgets = [%{"group" => "w", "name" => "Write", "cap" => 0}]

      assert {:reply, :halt, %{stop: "Stopped: " <> _why = said} = stopped} =
               ctx |> given(%{group_budgets: budgets}) |> BudgetGate.call()

      assert Gate.refusal?(said)
      refute Map.has_key?(stopped, :hold)
      assert InFlight.held(ctx.site.id) == []
    end
  end
end
