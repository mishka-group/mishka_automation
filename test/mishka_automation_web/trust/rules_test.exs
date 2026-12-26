# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.RulesTest do
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.BlockRule
  alias MishkaAutomation.StepRun
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.Trust.Rules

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

  defp since(ctx), do: MishkaAutomation.Workflow.Trust.month_start(ctx.site.id)

  test "each kind draws the engine's rule and its step types, reading nothing" do
    {kinds, tables} = queries(fn -> Rules.kinds() end)

    assert tables == []
    assert Enum.map(kinds, & &1.key) == Gate.kinds()
    assert Enum.map(kinds, & &1.cells) == Enum.map(Gate.kinds(), &Gate.cells/1)
    assert "http" in kind(kinds, "outside").steps
    refute Enum.any?(kinds, &(&1.key == "failed"))
  end

  test "this month's calls of each kind, in two queries, counted only on the reader's sites",
       ctx do
    run = run!(ctx)

    step_runs!(ctx, run, [
      {"outside", :alone},
      {"outside", :asked},
      {"outside", :refused},
      {"undo", :alone},
      {"read", :alone},
      {"read", :refused}
    ])

    {{:ok, month}, tables} = queries(fn -> Rules.month(ctx.admin, since(ctx)) end)

    assert [_, _] = tables

    assert unmarked(month.kinds["outside"]) ==
             "3 calls this month, 1 asked a person first, 1 refused"

    assert unmarked(month.kinds["undo"]) == "1 call this month, none asked a person"
    assert unmarked(month.kinds["permanent"]) == "No calls this month yet"

    assert unmarked(month.kinds["read"]) ==
             "2 calls this month, none asked a person, 1 refused"

    assert month.numbers["outside"] == %{calls: 3, asked: 1, refused: 1}
    assert month.numbers["read"] == %{calls: 2, asked: 0, refused: 1}

    other = automation_site(%{})
    step_runs!(other, run!(other), [{"outside", :asked}, {"outside", :alone}])
    master = create_user_with_permissions!(["*"])

    assert {:ok, %{kinds: %{"outside" => own}}} = Rules.month(ctx.admin, since(ctx))
    assert unmarked(own) =~ "3 calls this month"
    assert {:ok, %{kinds: %{"outside" => theirs}}} = Rules.month(other.admin, since(other))
    assert unmarked(theirs) =~ "2 calls this month"
    assert {:ok, %{kinds: %{"outside" => every}}} = Rules.month(master, since(ctx))
    assert unmarked(every) =~ "5 calls this month"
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

    assert Enum.map(Rules.risks(), & &1.key) == MishkaAutomation.RiskClass.known()
    assert %{name: "Payments"} = Enum.find(Rules.risks(), &(&1.key == "payments"))

    {:ok, %{risks: asked}} = Rules.month(ctx.admin, since(ctx))
    assert asked["payments"] == 2
    assert asked["delete"] == 1
    assert Map.get(asked, "sign_in", 0) == 0

    other = automation_site(%{})
    {:ok, %{risks: none}} = Rules.month(other.admin, since(other))
    assert Enum.all?(none, fn {_key, count} -> count == 0 end)
  end

  test "the blocklist rows count each rule's refusals this month; its drawer the last three",
       ctx do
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

    {rows, tables} =
      queries(fn ->
        BlockRule
        |> Ash.Query.for_read(:rows, %{}, opts(ctx))
        |> Ash.read!(opts(ctx))
      end)

    assert tables == ["mishka_automation_block_rules"]
    assert [http, deploy] = rows
    assert {http.pattern, http.refused_since} == {"http", 4}
    assert deploy.refused_since == 0
    assert MishkaAutomationWeb.Trust.Cells.refused_text(4) == "refused 4 times this month"
    assert MishkaAutomationWeb.Trust.Cells.refused_text(0) == "no step tried it this month"

    assert [{title, note}, _second, _third] = Rules.last_hits(http)
    assert title =~ "Counted"
    assert note =~ "run #"

    other = automation_site(%{})

    assert [] =
             BlockRule |> Ash.Query.for_read(:rows, %{}, opts(other)) |> Ash.read!(opts(other))
  end

  test "Add a rule offers every installed step type, then every tool" do
    options = Rules.block_options()

    {types, tools} =
      Enum.split_with(options, fn {label, _value} -> unmarked(label) =~ "Step type: " end)

    assert {"Step type: Call a web address · http", "http"} in Enum.map(types, fn {l, v} ->
             {unmarked(l), v}
           end)

    assert tools != []

    assert Enum.all?(tools, fn {label, _value} ->
             String.starts_with?(unmarked(label), "Tool: ")
           end)

    assert Enum.take(options, length(types)) == types
  end
end
