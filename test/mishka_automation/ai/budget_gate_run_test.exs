# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.BudgetGateRunTest.Ask do
  @moduledoc false
  use MishkaAutomation.StepType,
    key: "test.budget_ask",
    label: "Ask a model",
    summary: "Asks the default job one question, as an AI step does.",
    kind: :auto,
    effect: :none,
    outcomes: ["ok"]

  alias MishkaAutomation.AI.Call

  @impl Jido.Action
  def run(_params, context) do
    %{
      site_id: context.site_id,
      job: "default",
      run_id: context.run_id,
      step_id: context.step_id,
      visit: context.visit,
      actor_id: context.actor && context.actor.id,
      messages: [%{role: "user", content: "Two words for hello."}],
      max_tokens: 100
    }
    |> Call.text()
    |> case do
      {:ok, answer} ->
        {:ok, %{outcome: "ok", output: %{"model" => answer.model}, log: said(answer.fell_back)}}

      {:error, sentence} ->
        {:error, %{message: sentence, retryable: false}}
    end
  end

  defp said(%{said: said}), do: [%{level: "warn", message: said}]
  defp said(_none), do: []
end

defmodule MishkaAutomation.Test.Hooks.BudgetAskSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.AI.BudgetGateRunTest.Ask]}}
end

defmodule MishkaAutomation.AI.BudgetGateRunTest do
  @moduledoc """
  The budget gate in a run (#258, the acceptance of #18): a step that would pass its budget, or
  the day's limit, fails at once and the stand-in provider is never called; at 80% the step runs
  on its job's cheaper model and its log says so.
  """
  # A step type is plugged in on a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.{Run, RunEvent}
  alias MishkaAutomation.Test.AI

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.BudgetAskSteps)
  end

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      prices: %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "1000"}}
    )

    %{stand_in: stand_in}
  end

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Ask"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "g",
          "type" => "test.budget_ask",
          "name" => "Ask",
          "retry" => %{"max_attempts" => 3}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp lines(ctx, run) do
    RunEvent
    |> Ash.Query.for_read(:journal, %{run_id: run.id}, opts(ctx))
    |> Ash.read!()
    |> Enum.map(&unmarked(&1.message))
  end

  defp asked?(%{port: port}) do
    receive do
      {:ai_stand_in, ^port, _seen} -> true
    after
      0 -> false
    end
  end

  test "a run that would pass its budget stops before the call, without a retry", ctx do
    budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.50")
    ref = watch_telemetry([BudgetGate.checked_event()])

    run = run!(ctx)

    assert run.state == :failed
    refute asked?(ctx.stand_in)
    assert Enum.any?(lines(ctx, run), &(&1 =~ "Held: the site's budget of the month is spent."))

    site_id = ctx.site.id
    assert_received {_event, ^ref, _measured, %{site_id: ^site_id, decision: :stop}}
    refute_received {_event, ^ref, _measured, _meta}
  end

  test "a run that would pass the day's limit stops before the call", ctx do
    budget!(ctx.site, cap: 600)
    budget!(ctx.site, period: :day, cap: 2)
    usage!(ctx.site, cost: "1.50")

    run = run!(ctx)

    assert run.state == :failed
    refute asked?(ctx.stand_in)
    assert Enum.any?(lines(ctx, run), &(&1 =~ "Held: the site's budget of the day is spent."))
  end

  test "at 80% the step runs on its job's cheaper model and its log says so", ctx do
    budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "7.50")
    AI.expect_call(ctx.stand_in, {:text, "Hi", usage: %{in: 10, out: 100}})

    run = run!(ctx)

    assert run.state == :succeeded
    assert run.data["steps"]["ask"]["output"]["model"] == "stand-in-large"
    assert %{body: %{"model" => "stand-in-large"}} = AI.assert_asked(ctx.stand_in)

    assert Enum.any?(
             lines(ctx, run),
             &(&1 =~ "The cheaper model was used: the site's budget of the month is at 85%.")
           )
  end
end
