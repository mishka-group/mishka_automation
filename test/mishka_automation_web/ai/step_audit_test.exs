# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.StepAuditTest do
  @moduledoc """
  What the workflow editor's Audit says about AI steps (`MishkaAutomationWeb.AI.StepAudit`, #266), on
  `builder:audit:checks`: a model with no key, a judge that grades its own work, an agent with no
  most cost, a tool card nobody may answer, and the reads they take.
  """
  # The stand-in's provider kind is a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.AI.StepAudit
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Builder.Events

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    prices = Map.new(["stand-in-small", "stand-in-large"], &{&1, {1, 5}})
    %{models: models, provider: provider} = provider!(ctx, stand_in, prices: prices)
    workflow = create_workflow!(%{project_id: ctx.project.id, name: "Desk"}, opts(ctx))
    %{stand_in: stand_in, models: models, provider: provider, workflow: workflow}
  end

  defp provider!(ctx, stand_in, extra), do: AI.provider!(stand_in, extra ++ opts(ctx))

  defp step(type, settings),
    do: %{"id" => "ask", "group" => "g", "type" => type, "name" => "Ask", "settings" => settings}

  defp dumped(steps) do
    {:ok, graph} =
      %{
        "meta" => %{"name" => "Desk"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => steps
      }
      |> Document.to_graph()
      |> Graph.builder()

    Graph.dump(graph)
  end

  defp ctx_of(ctx), do: %{actor: ctx.admin, site_id: ctx.site.id, id: ctx.workflow.id}

  defp found(steps, ctx), do: steps |> dumped() |> StepAudit.findings(ctx_of(ctx))
  defp rules(steps, ctx), do: steps |> found(ctx) |> Enum.map(& &1.rule)

  defp agent(settings),
    do: step("ai.agent", Map.merge(%{"prompt" => "x", "max_cost" => 0.5}, settings))

  test "a step whose job has a model with a key says nothing, and one with none says so", ctx do
    assert rules([step("ai.generate", %{"prompt" => "x"})], ctx) == []

    assert [%{rule: "ai_no_key", level: :warning, node: "ask", field: "model"} = finding] =
             found([step("ai.generate", %{"prompt" => "x", "job" => "writing"})], ctx)

    assert unmarked(finding.detail) =~ "\"Writing\" has no model"
  end

  test "a model whose provider lost its key, is off or is gone says which", ctx do
    model = ctx.models["stand-in-small"]
    asks = [step("ai.generate", %{"prompt" => "x", "model_id" => model.id})]
    assert found(asks, ctx) == []

    MishkaAutomation.ModelProviderKey
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.each(&Ash.destroy!(&1, tenant: ctx.site.id, authorize?: false))

    assert [%{rule: "ai_no_key", detail: detail}] = found(asks, ctx)
    assert detail =~ "has no key"

    gone = [step("ai.generate", %{"prompt" => "x", "model_id" => Ash.UUID.generate()})]
    assert [%{detail: detail}] = found(gone, ctx)
    assert detail =~ "not on this site"
  end

  test "a judge on a compared model is said, and one apart is not", ctx do
    provider!(ctx, ctx.stand_in, job: "judge", models: ["judge-model"], fallback: false)
    provider!(ctx, ctx.stand_in, job: "writing", models: ["writing-model"], fallback: false)
    compare = &[step("ai.compare", %{"prompt" => "x", "candidates" => &1})]

    assert rules(compare.([%{"job" => "writing"}, %{"job" => "default"}]), ctx) == []

    judge =
      MishkaAutomation.ModelJob
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.find(&(&1.job == "judge"))

    assert [%{rule: "ai_judge", node: "ask", field: "candidates"}] =
             found(compare.([%{"job" => "writing"}, %{"model_id" => judge.model_id}]), ctx)
  end

  test "an agent with no most cost says so", ctx do
    assert rules([agent(%{"max_cost" => nil})], ctx) == ["ai_no_cap"]
    assert rules([agent(%{})], ctx) == []
  end

  test "an agent whose model has no known price says what stops it, whatever its most cost",
       ctx do
    %{models: models} =
      provider!(ctx, ctx.stand_in, job: "writing", models: ["nobodys-model"], fallback: false)

    id = models["nobodys-model"].id

    for settings <- [
          %{"job" => "writing"},
          %{"job" => "writing", "max_cost" => nil},
          %{"model_id" => id}
        ] do
      assert [%{rule: "ai_no_price", level: :warning, node: "ask", field: "max_cost"} = finding] =
               found([agent(settings)], ctx)

      assert unmarked(finding.detail) =~ "No price is known for nobodys-model"
      assert finding.detail =~ "Most rounds and Most tool calls still stop it"
    end

    assert rules([step("ai.generate", %{"prompt" => "x", "model_id" => id})], ctx) == []

    models["nobodys-model"]
    |> Ash.Changeset.for_update(:update, %{price_in: 0, price_out: 0}, opts(ctx))
    |> Ash.update!()

    assert rules([agent(%{"model_id" => id})], ctx) == [], "a price of 0 is a price"
  end

  test "a tool that always asks, whose cards nobody named may answer, says so", ctx do
    tool = "automation:run:read"
    stranger = create_user!(site_id: create_site!().id, email: "away@elsewhere.test")

    asks = fn names ->
      rules([agent(%{"tools" => [tool], "ask_before" => [tool], "answered_by" => names})], ctx)
    end

    assert asks.(["user:" <> stranger.id]) == ["ai_nobody_answers"]
    assert asks.(["role:editor"]) in [[], ["ai_nobody_answers"]]
    assert asks.(["user:" <> stranger.id, "user:" <> ctx.admin.id]) == []
    assert asks.(["user:not-an-id"]) == ["ai_nobody_answers"]
    assert asks.([]) == []
    assert asks.(["permission:admin:dashboard:automation:decision"]) == []

    alone = %{"tools" => [tool], "answered_by" => ["user:" <> stranger.id]}
    assert rules([agent(alone)], ctx) == [], "a read runs alone at level 2, so no card is opened"
  end

  test "reaches the editor through the registry, for a workflow only", ctx do
    document = dumped([agent(%{"max_cost" => nil})])

    given = fn editor ->
      Events.audit_checks([], %{editor: editor, document: document, ctx: ctx_of(ctx)})
    end

    assert Enum.any?(given.(WorkflowKind.key()), &(&1.rule == "ai_no_cap"))
    refute Enum.any?(given.("page"), &(&1.rule == "ai_no_cap"))
  end

  test "a draft with no AI step reads nothing, and more AI steps read no more", ctx do
    log = step("flow.log", %{"message" => "x"})
    assert {[], []} = queries(fn -> found([log], ctx) end)

    one = [step("ai.generate", %{"prompt" => "x"})]
    three = for n <- 1..3, do: Map.put(hd(one), "id", "ask#{n}")
    {[], asked} = queries(fn -> found(one, ctx) end)
    assert length(asked) == 5
    assert {[], ^asked} = queries(fn -> found(three, ctx) end)
  end
end
