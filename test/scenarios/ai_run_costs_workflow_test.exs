# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIRunCostsWorkflowTest do
  @moduledoc """
  What a run with AI steps cost, as the pages say it (#266): the real engine runs a workflow that
  writes (`ai.generate`), compares three models with a judge (`ai.compare`) and lets a model use a
  tool (`ai.agent`), against stand-in providers with prices of their own, and One run, Runs and
  Workflows then show the numbers of its usage rows: each step's calls and cost in its Cost tab,
  a row for each candidate and the judge, a row for each turn, and the run's sum. Near a budget's
  warning line an agent's turns run on the cheaper model, and One run's Facts say why (#282).
  """
  # The step types, the hub's test tools and the stand-ins' providers are plugins on global
  # events; serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun, Usage}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, Spend}
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Run.Costs
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @runs "/admin/dashboard/automation/runs"
  @workflows "/admin/dashboard/automation/workflows"
  @read "hub_test:project:read"
  @prices %{
    "default" => {3, 15},
    "writing" => {2, 10},
    "fast_cheap" => {1, 5},
    "hardest" => {15, 75},
    "judge" => {5, 25}
  }

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@read), :alone)

    stands =
      Map.new(@prices, fn {job, price} ->
        stand_in = AI.stand_in!()
        model = "#{job}-model"

        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          models: [model],
          prices: %{model => price},
          job: job,
          fallback: false
        )

        {job, stand_in}
      end)

    %{stands: stands}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}

  defp workflow!(ctx) do
    steps = [
      step("write", "ai.generate", %{"prompt" => "Write about {{input.post}}", "max_tokens" => 60}),
      step("pick", "ai.compare", %{
        "candidates" => Enum.map(["writing", "fast_cheap", "hardest"], &%{"job" => &1}),
        "prompt" => "Write a title.",
        "max_tokens" => 60,
        "rubric" => "The shortest clear title wins."
      }),
      step("agent", "ai.agent", %{
        "prompt" => "Look at the projects.",
        "tools" => [@read],
        "max_tokens" => 128
      })
    ]

    %{
      project_id: ctx.project.id,
      draft: %{
        "meta" => %{"name" => "Costs"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
        "steps" => steps,
        "pipes" => [
          %{"from" => "write", "to" => "pick"},
          %{"from" => "pick", "to" => "agent"}
        ]
      }
    }
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp expect!(ctx) do
    usage = [usage: %{in: 2_000, out: 300}]
    ask = &AI.expect_call(ctx.stands[&1], &2)

    ask.("default", {:text, "A post", usage: %{in: 1_000, out: 500}})
    for job <- ["writing", "fast_cheap", "hardest"], do: ask.(job, {:text, job, usage})

    ask.(
      "judge",
      {:object, %{"winner" => "A", "ranking" => ["A", "B", "C"], "why" => "It is clear."}}
    )

    ask.("default", {:tool_calls, [{"hub_test-project-read", %{}}]})
    ask.("default", {:text, "Done.", usage: %{in: 4_000, out: 100}})
  end

  # The sums a page should say, from the usage rows of the run by the step that made them.
  defp by_step(ctx, run) do
    opts = [tenant: ctx.site.id, authorize?: false]
    query = &Ash.Query.filter(&1, run_id == ^run.id)
    steps = StepRun |> query.() |> Ash.read!(opts) |> Map.new(&{&1.id, &1.step_id})

    Usage
    |> query.()
    |> Ash.read!(opts)
    |> Enum.group_by(&steps[&1.step_run_id])
  end

  defp spent(rows),
    do: %{
      cost: Enum.reduce(rows, Decimal.new(0), &Decimal.add(&1.cost, &2)),
      unpriced_calls: Enum.count(rows, &(&1.cost_from in [:none, :partial]))
    }

  defp open(user, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
    render_async(view)
    view
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(
      &(&1
        |> LazyHTML.text()
        |> unmarked()
        |> String.replace(~r/\s+/, " ")
        |> String.trim())
    )
  end

  test "an agent near a budget's warning line runs on the cheaper model, and One run says why",
       ctx do
    stand_in = AI.stand_in!()

    # 100 tokens at most cost $1 at worst on the small model: past the warning line at $7.50.
    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      job: "default",
      fallback: true,
      prices: %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "1000"}}
    )

    Spend.budget!(ctx.site, cap: 10)
    Spend.usage!(ctx.site, cost: "7.50")
    AI.expect_call(stand_in, {:tool_calls, [{"hub_test-project-read", %{}}]})
    AI.expect_call(stand_in, {:text, "Done.", usage: %{in: 10, out: 50}})

    agent =
      step("agent", "ai.agent", %{
        "prompt" => "Look at the projects.",
        "tools" => [@read],
        "max_tokens" => 100
      })

    workflow =
      %{
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => "Near the cap"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "agent", "name" => "agent"}],
          "steps" => [agent],
          "pipes" => []
        }
      }
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    assert run.state == :succeeded, inspect(run.error)

    assert %{"why" => "budget", "said" => said} =
             run.data["steps"]["agent"]["output"]["fell_back"]

    assert said =~ "The cheaper model was used"

    lines =
      MishkaAutomation.RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert length(lines) == 2
    assert Enum.all?(lines, &(&1.message =~ said))

    for user <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      view = open(user, "#{@runs}/#{run.id}")
      assert [line] = texts(view, "[data-testid=run-cheaper-line]")
      assert line == said |> unmarked() |> String.replace(~r/\s+/, " ")
    end
  end

  test "the pages say what the usage rows of generate, compare and agent add up to", ctx do
    workflow = workflow!(ctx)
    expect!(ctx)
    run = start_run!(%{workflow_id: workflow.id, input: %{"post" => "Elixir 2"}}, opts(ctx))
    drain()

    run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    assert run.state == :succeeded, inspect(run.error)

    rows = by_step(ctx, run)

    assert Map.new(rows, fn {step, calls} -> {step, length(calls)} end) ==
             %{"write" => 1, "pick" => 4, "agent" => 2}

    total = rows |> Map.values() |> List.flatten() |> spent()
    assert Decimal.gt?(total.cost, Decimal.new("0.05"))

    for {step, calls} <- rows do
      view = open(ctx.admin, "#{@runs}/#{run.id}?step=#{step}&tab=cost")

      assert [model] = texts(view, "[data-testid=run-cost-model]")
      assert model =~ "Model calls #{length(calls)} "
      assert [cost] = texts(view, "[data-testid=run-cost-cost]")
      assert cost =~ Costs.text(spent(calls), 3)

      assert Enum.sort(texts(view, "[data-testid=run-call-cost]")) ==
               calls |> Enum.map(&Costs.text(spent([&1]), 4)) |> Enum.sort()

      assert texts(view, "[data-testid=run-budget-spent]") == [Costs.text(total, 3) <> " spent"]
    end

    compare = open(ctx.admin, "#{@runs}/#{run.id}?step=pick&tab=cost")

    assert Enum.sort(texts(compare, "[data-testid=run-call-name]")) == [
             "Candidate: Fast and cheap",
             "Candidate: Hardest work",
             "Candidate: Writing",
             "Judge"
           ]

    agent = open(ctx.admin, "#{@runs}/#{run.id}?step=agent&tab=cost")
    assert texts(agent, "[data-testid=run-call-name]") == ["Turn 1", "Turn 2"]
    assert [tools] = texts(agent, "[data-testid=run-cost-tools]")
    assert tools =~ "Tool calls 1 "

    assert [listed] = ctx.admin |> open(@runs) |> texts("[data-testid=run-cost]")
    assert listed =~ Costs.text(total)
    assert [a_run] = ctx.admin |> open(@workflows) |> texts("[data-testid=workflow-cost]")
    assert a_run =~ Costs.text(total)
  end
end
