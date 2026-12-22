# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AINoPriceWorkflowTest do
  @moduledoc """
  A workflow whose model nobody knows the price of (#266): the real engine runs an agent on a
  stand-in with no price. What its calls cost is unknown, never free: the step's output, its Log,
  its card's proof, the Turns tab and the workflow's own page all say "no price"; "Most cost"
  cannot stop it, and its rounds and its tool calls do. A model whose price is typed as 0 is really
  free and reads $0.00.
  """
  # The step types, the hub's test tools and the stand-in's provider are plugins on global events;
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{AgentTurn, Run, RunEvent, Usage, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @runs "/admin/dashboard/automation/runs"
  @workflows "/admin/dashboard/automation/workflows"
  @read "hub_test:project:read"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@read), :alone)
    %{stand_in: AI.stand_in!()}
  end

  defp provider!(ctx, prices \\ %{}) do
    AI.provider!(ctx.stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["nobodys-model"],
      prices: prices,
      fallback: false
    )
  end

  defp run!(ctx, settings, after_it \\ []) do
    settings =
      Map.merge(
        %{"prompt" => "Look at the projects.", "tools" => [@read], "max_tokens" => 128},
        settings
      )

    agent = %{
      "id" => "agent",
      "group" => "agent",
      "type" => "ai.agent",
      "name" => "Agent",
      "settings" => settings
    }

    workflow =
      %{
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => "No price"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => for(%{"id" => id} <- [agent | after_it], do: %{"key" => id, "name" => id}),
          "steps" => [agent | after_it],
          "pipes" => for(%{"id" => id} <- after_it, do: %{"from" => "agent", "to" => id})
        }
      }
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    {workflow, Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)}
  end

  defp of_run(ctx, resource, run),
    do:
      resource
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp looks(count),
    do: for(_turn <- 1..count, do: {:tool_calls, [{"hub_test-project-read", %{}}]})

  defp master!(ctx) do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    master
  end

  defp open(user, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
    render_async(view)
    view
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> unmarked()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  test "Most cost never stops an agent on a model with no price; its rounds do", ctx do
    provider!(ctx)
    for turn <- looks(3), do: AI.expect_call(ctx.stand_in, turn)
    {_workflow, run} = run!(ctx, %{"max_cost" => 0.01, "rounds" => 3})

    assert %{"capped" => "rounds", "turns" => 3} = run.data["steps"]["agent"]["output"]
    assert Enum.all?(of_run(ctx, Usage, run), &(&1.cost_from == :none))
  end

  test "Most cost stops the same agent once its model has a price", ctx do
    provider!(ctx, %{"nobodys-model" => {3_000, 15_000}})
    AI.expect_call(ctx.stand_in, hd(looks(1)))
    {_workflow, run} = run!(ctx, %{"max_cost" => 0.01, "rounds" => 3})

    assert %{"capped" => "cost", "turns" => 1} = run.data["steps"]["agent"]["output"]
  end

  test "its most tool calls refuses a call past it, priced or not", ctx do
    provider!(ctx)
    for turn <- looks(2), do: AI.expect_call(ctx.stand_in, turn)
    AI.expect_call(ctx.stand_in, {:text, "Done."})
    {_workflow, run} = run!(ctx, %{"max_tool_calls" => 1, "rounds" => 3})

    states =
      ctx
      |> of_run(AgentTurn, run)
      |> Enum.flat_map(& &1.calls)
      |> Enum.frequencies_by(& &1["state"])

    assert states == %{"ran" => 1, "capped" => 1}
  end

  test "a run on a model with no price says no price wherever its cost is said", ctx do
    provider!(ctx)
    AI.expect_call(ctx.stand_in, hd(looks(1)))
    AI.expect_call(ctx.stand_in, {:text, "Two projects."})

    ask = %{
      "id" => "ask",
      "group" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Good?", "answered_by" => ["user:" <> ctx.admin.id]}
    }

    {workflow, run} = run!(ctx, %{}, [ask])

    assert %{"cost" => nil, "unpriced_calls" => 2} = run.data["steps"]["agent"]["output"]["usage"]

    lines = for %{kind: "model_call"} = line <- of_run(ctx, RunEvent, run), do: line
    assert [_one, _two] = lines
    assert Enum.all?(lines, &(unmarked(&1.message) =~ "no price."))
    refute Enum.any?(lines, &(&1.message =~ "$0"))

    [%{decision: card}] = of_run(ctx, Wait, run)
    assert %{"value" => "no price"} = Enum.find(card["proof"], &(&1["text"] == "Cost"))

    for user <- [ctx.admin, master!(ctx)] do
      turns =
        user
        |> open("#{@runs}/#{run.id}?step=agent&tab=ai.turns")
        |> text("[data-testid=run-turn-spent]")

      assert turns =~ "no price"
      refute turns =~ "$0"

      page = open(user, "#{@workflows}/#{workflow.id}")
      assert text(page, "[data-testid=fact-budget]") =~ "no price, no budget set"

      page |> element("[data-testid=lane-step-agent]") |> render_click()
      assert text(page, "[data-testid=step-drawer-cost-share]") == "Share of the cost no price"
    end
  end

  test "a model whose price is 0 is free, and says $0.00", ctx do
    provider!(ctx, %{"nobodys-model" => {0, 0}})
    AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
    {workflow, run} = run!(ctx, %{})

    assert %{"cost" => cost, "unpriced_calls" => 0} =
             run.data["steps"]["agent"]["output"]["usage"]

    assert cost == 0

    assert ctx.admin
           |> open("#{@workflows}/#{workflow.id}")
           |> text("[data-testid=fact-budget]") =~ "$0.00, no budget set"
  end
end
