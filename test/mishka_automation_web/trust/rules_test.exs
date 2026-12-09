# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.RulesTest do
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.StepRun
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.Trust.{Page, Rules}

  setup :automation_site

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Counted"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "wait",
          "type" => "delay",
          "name" => "Wait",
          "group" => "g",
          "settings" => %{"seconds" => 60}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
  end

  defp step_runs!(ctx, run, rows) do
    for {{kind, way}, n} <- Enum.with_index(rows) do
      Ash.Seed.seed!(StepRun, %{
        site_id: ctx.site.id,
        run_id: run.id,
        step_id: "s#{n}",
        type: "http",
        key: "#{run.id}:#{n}",
        execution_id: "#{run.id}:#{n}",
        risk_kind: kind,
        level_gate: way
      })
    end
  end

  defp kind(kinds, key), do: Enum.find(kinds, &(&1.key == key))

  test "each kind draws the engine's rule, its step types and this month's calls", ctx do
    run = run!(ctx)

    step_runs!(ctx, run, [
      {"outside", :alone},
      {"outside", :asked},
      {"outside", :refused},
      {"undo", :alone},
      {"read", nil}
    ])

    {kinds, tables} = queries(fn -> Rules.kinds(ctx.admin, Page.month_start()) end)

    assert tables == ["mishka_automation_step_runs"]
    assert Enum.map(kinds, & &1.key) == Gate.kinds() ++ ["failed"]
    assert Enum.map(kinds, & &1.cells) |> Enum.take(4) == Enum.map(Gate.kinds(), &Gate.cells/1)

    outside = kind(kinds, "outside")
    assert outside.month == "3 calls this month, 1 asked a person first, 1 refused"
    assert "http" in outside.steps
    refute outside.sample?

    assert kind(kinds, "undo").month == "1 call this month, none asked a person"
    assert kind(kinds, "read").month == "No calls this month yet"
    assert %{sample?: true, steps: []} = kind(kinds, "failed")
  end

  test "a site counts its own steps; a master on All sites counts every site", ctx do
    step_runs!(ctx, run!(ctx), [{"outside", :alone}])

    other = automation_site(%{})
    step_runs!(other, run!(other), [{"outside", :asked}, {"outside", :alone}])

    master = create_user_with_permissions!(["*"])
    since = Page.month_start()

    assert kind(Rules.kinds(ctx.admin, since), "outside").month =~ "1 call this month"
    assert kind(Rules.kinds(other.admin, since), "outside").month =~ "2 calls this month"
    assert kind(Rules.kinds(master, since), "outside").month =~ "3 calls this month"
  end

  defp card!(ctx, run, class) do
    Ash.Seed.seed!(MishkaAutomation.Wait, %{
      site_id: ctx.site.id,
      run_id: run.id,
      step_id: "ask",
      key: Ecto.UUID.generate(),
      kind: :decision,
      purpose: :level_gate,
      state: :open,
      decision: %{},
      card_class: "risk",
      risk_class: class
    })
  end

  test "each risk class the plugins bring, with how many cards asked about it this month", ctx do
    run = run!(ctx)
    card!(ctx, run, "payments")
    card!(ctx, run, "payments")
    card!(ctx, run, "delete")
    card!(ctx, run, nil)

    {risks, tables} = queries(fn -> Rules.risks(ctx.admin, Page.month_start()) end)

    assert tables == ["mishka_automation_waits"]
    assert Enum.map(risks, & &1.key) == MishkaAutomation.RiskClass.known()
    assert %{name: "Payments", asked: 2} = Enum.find(risks, &(&1.key == "payments"))
    assert %{asked: 1} = Enum.find(risks, &(&1.key == "delete"))
    assert %{asked: 0} = Enum.find(risks, &(&1.key == "sign_in"))

    other = automation_site(%{})
    assert Enum.all?(Rules.risks(other.admin, Page.month_start()), &(&1.asked == 0))
  end

  test "the blocklist: each rule with its refusals this month and the last ones", ctx do
    {:ok, _rule} = MishkaAutomation.block_step("http", "No calls out.", opts(ctx))
    {:ok, _rule} = MishkaAutomation.block_step("deploy.*", "A person deploys.", opts(ctx))
    run = run!(ctx)

    for n <- 1..4 do
      Ash.Seed.seed!(StepRun, %{
        site_id: ctx.site.id,
        run_id: run.id,
        step_id: "call#{n}",
        type: "http",
        key: "#{run.id}:b#{n}",
        execution_id: "#{run.id}:b#{n}",
        state: :failed,
        level_gate: :blocked,
        blocked_by: "http"
      })
    end

    {rules, tables} = queries(fn -> Rules.blocked(ctx.admin, Page.month_start()) end)

    assert tables == ["mishka_automation_block_rules", "mishka_automation_step_runs"]
    assert [http, deploy] = rules
    assert {http.rule, http.refused, http.hits} == {"http", 4, "refused 4 times this month"}
    assert {deploy.refused, deploy.hits} == {0, "never tried this month"}

    assert [{title, note}, _second, _third] = Rules.last_hits(http)
    assert title =~ "Counted"
    assert note =~ "run #"

    other = automation_site(%{})
    assert Rules.blocked(other.admin, Page.month_start()) == []

    master = create_user_with_permissions!(["*"])
    assert [%{site: name}, _deploy] = Rules.blocked(master, Page.month_start())
    assert name == ctx.site.name
  end
end
