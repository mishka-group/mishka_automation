# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.AllowanceTest do
  @moduledoc """
  The limits of a run hold for the team it gave work to (#58, `MishkaAutomation.Bots.Allowance`): what the run spent, what
  the team spent for it and what its wakes spend now all count, a part's too, and a call that would pass it is stopped
  before the provider is asked. A run with no limit asks nothing.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk
  import MishkaAutomation.Test.Spend, only: [usage!: 2]

  require Ash.Query

  alias MishkaAutomation.{Bot, BotItem, Model}
  alias MishkaAutomation.Bots.{Allowance, Errand, Handoffs, Wakes}
  alias MishkaAutomation.Hooks.BotAllowance

  setup :site
  setup :automation_site
  setup :desk

  setup ctx do
    team = team!(ctx, name: "Desk", lead_name: "Lead")
    lead = Ash.get!(Bot, now(team).lead_id, tenant: team.site_id, authorize?: false)
    %{team: team, lead: lead, checker: bot!(ctx, %{name: "Checker", team_id: team.id})}
  end

  defp draft(ctx, fields) do
    Map.merge(
      %{
        "meta" => %{"name" => "Letters"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "ask",
            "type" => "team.give",
            "name" => "Ask",
            "group" => "main",
            "settings" => %{"team_id" => ctx.team.id, "text" => "Answer it."}
          }
        ]
      },
      fields
    )
  end

  defp start!(ctx, fields \\ %{}) do
    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: draft(ctx, fields)}, opts(ctx))

    start_run!(%{workflow_id: workflow.id}, opts(ctx))
  end

  defp gives(ctx, run, visit, budgets),
    do:
      Errand.open(ctx.team.id, "Do it.", %{
        site_id: ctx.site.id,
        scope: "run:1",
        step_id: "ask",
        visit: visit,
        actor: ctx.admin,
        started_by_kind: :person,
        run_id: run.id,
        origin: nil,
        group_budgets: budgets
      })

  defp limit(cap, group \\ "*"), do: %{"group" => group, "name" => group, "cap" => cap}

  defp cost!(ctx, run_id, cost, attrs \\ []),
    do: usage!(ctx.site, [run_id: run_id, cost: cost] ++ attrs)

  defp same?(one, two), do: Decimal.eq?(one, Decimal.new(two))

  test "what the run and the team spent for it is not there twice", ctx do
    run = start!(ctx)
    cost!(ctx, run.id, "0.20")
    cost!(ctx, run.id, "0.30", groups: ["main", "*"])

    {:ok, item} = gives(ctx, run, 1, [limit(2, "main"), limit(1)])
    assert same?(item.max_cost, "0.70")

    {:ok, item} = Wakes.begin(item)
    cost!(ctx, item.run_id, "0.10")
    # Its own spend is the gate's to count.
    assert same?(Allowance.left(item), "0.70")

    {:ok, %{state: :parts} = item} =
      Handoffs.hand_on(item, ["Checker: Check it."], Decimal.new("0.10"))

    [part] = BotItem |> Ash.Query.filter(parent_id == ^item.id) |> Ash.read!(opts(ctx))
    {:ok, part} = Wakes.begin(part)
    cost!(ctx, part.run_id, "0.15")
    assert same?(Allowance.left(part), "0.60")

    # Another item of the same run stands behind both.
    {:ok, second} = gives(ctx, run, 2, [limit(1)])
    assert same?(Allowance.left(second), "0.45")

    assert {:error, %{message: said, retryable: false}} = gives(ctx, run, 3, [limit(0.5)])
    assert unmarked(said) =~ "Stopped"
  end

  test "the budget gate hears of it, and no call of another run is touched", ctx do
    run = start!(ctx)
    {:ok, item} = gives(ctx, run, 1, [limit(1)])
    {:ok, item} = Wakes.begin(item)
    request = %{team_id: ctx.team.id, run_id: item.run_id, group_budgets: []}

    assert {:reply, %{request: %{group_budgets: [%{group: "*", cap: 1.0}]}}} =
             BotAllowance.call(%{site_id: ctx.site.id, request: request})

    {:ok, free} = gives(ctx, run, 2, nil)
    {:ok, free} = Wakes.begin(free)

    for other <- [
          %{request | run_id: free.run_id},
          %{request | run_id: run.id},
          %{request | team_id: nil}
        ] do
      data = %{site_id: ctx.site.id, request: other}
      assert {:reply, ^data} = BotAllowance.call(data)
    end
  end

  test "a wake that would pass the run's limit is stopped before the model is asked", ctx do
    for model <- Ash.read!(Model, opts(ctx)),
        do: Ash.Seed.update!(model, %{price_in: Decimal.new(0), price_out: Decimal.new(10_000)})

    run = start!(ctx, %{"limits" => %{"max_cost" => 0.01}})
    drain()

    assert [%{state: :failed, max_cost: %Decimal{}} = item] = Ash.read!(BotItem, opts(ctx))
    assert unmarked(item.note) =~ "budget for one run of this workflow"
    assert told() == ""

    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert %{"outcome" => "failed"} = run.data["steps"]["ask"]
  end
end
