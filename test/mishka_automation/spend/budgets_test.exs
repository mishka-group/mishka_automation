# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.BudgetsTest do
  @moduledoc """
  The reads of the Budgets part (#267): This month, Today and By model are the same numbers
  Spend keeps (`MishkaAutomation.Spend.spent/3`, `MishkaAutomation.Spend.Page.month/3`), each in
  the queries its moduledoc names; one site never counts another's; and the budget rows read
  what each budget spent in the one query of their page.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.{Budget, Plugins, Spend}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Spend.Budgets
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Test.AI

  setup do
    %{site: site, admin: admin, workflow: workflow} = live_workflow()
    %{site: other} = live_workflow()
    %{site: site, admin: admin, workflow: workflow, other: other, today: Spend.today(site.id)}
  end

  defp tables(sources), do: Enum.reject(sources, &is_nil/1)

  describe "This month" do
    test "is Spend's month: the total, each day, the caps and what is left, in two queries",
         ctx do
      first = Date.beginning_of_month(ctx.today)
      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "4.50")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "0.50")
      usage!(ctx.site, day: Date.add(first, -1), cost: "70")
      usage!(ctx.other, cost: "9")
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 20)

      {month, sources} = queries(fn -> Budgets.month(ctx.site.id, ctx.admin) end)

      assert length(tables(sources)) == 2
      assert Decimal.equal?(month.spent, "5.00")
      assert Decimal.equal?(month.spent, Spend.spent(ctx.site.id, :site, :month))
      assert Decimal.equal?(month.spent, SpendPage.month(ctx.site.id, ctx.admin).spent)
      assert Decimal.equal?(month.cap, 600) and Decimal.equal?(month.day_cap, 20)
      assert Decimal.equal?(month.left, "595.00")
      assert month.first == first and month.today == ctx.today
      assert length(month.days) == Date.days_in_month(ctx.today)
      assert Decimal.equal?(Enum.at(month.days, ctx.today.day - 1), "5.00")
      assert month.days |> Enum.drop(ctx.today.day) |> Enum.all?(&is_nil/1)
    end

    test "a site with no budget has no cap and nothing left to count", ctx do
      month = Budgets.month(ctx.site.id, ctx.admin)
      assert month.cap == nil and month.day_cap == nil and month.left == nil
      assert Decimal.equal?(month.spent, 0)
    end

    test "every site at once (nil) counts each site's and sums their caps", ctx do
      usage!(ctx.site, cost: "2")
      usage!(ctx.other, cost: "3")
      budget!(ctx.site, cap: 100)
      budget!(ctx.other, cap: 50)

      master = %MishkaCmsCore.Accounts.User{id: Ecto.UUID.generate(), site_id: nil}
      month = Budgets.month(nil, master)
      assert Decimal.compare(month.spent, 5) != :lt
      assert Decimal.compare(month.cap, 150) != :lt
    end

    test "a site admin reads only their own site: every site, or another, is zeros", ctx do
      usage!(ctx.other, cost: "3")
      budget!(ctx.other, cap: 50)

      for site_id <- [nil, ctx.other.id] do
        month = Budgets.month(site_id, ctx.admin)
        assert Decimal.equal?(month.spent, 0) and month.cap == nil
        assert Budgets.today(site_id, ctx.admin).spenders == []
        assert Budgets.models(site_id, ctx.admin).parts |> Enum.all?(&Decimal.equal?(&1.cost, 0))
      end
    end

    test "site_month is one site's month budget and what it leaves, in one query; none on All sites",
         ctx do
      usage!(ctx.site, cost: "12.50")
      usage!(ctx.other, cost: "40")
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 20)
      budget!(ctx.other, cap: 100)

      {month, sources} = queries(fn -> Budgets.site_month(ctx.site.id, ctx.admin) end)
      assert length(tables(sources)) == 1
      assert Decimal.equal?(month.cap, 600) and Decimal.equal?(month.left, "587.50")
      assert Decimal.equal?(month.left, Budgets.month(ctx.site.id, ctx.admin).left)

      master = %MishkaCmsCore.Accounts.User{id: Ecto.UUID.generate(), site_id: nil}
      assert {%{cap: nil, left: nil}, none} = queries(fn -> Budgets.site_month(nil, master) end)
      assert tables(none) == []
      assert Decimal.equal?(Budgets.site_month(ctx.other.id, master).left, 60)
      assert Budgets.site_month(ctx.other.id, ctx.admin) == %{cap: nil, left: nil}
    end
  end

  describe "Today" do
    test "is today's spend by hour with the workflows that spent most, in three queries", ctx do
      %{workflow: second} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      run = Ecto.UUID.generate()
      usage!(ctx.site, workflow_id: ctx.workflow.id, run_id: run, cost: "1.25")
      usage!(ctx.site, workflow_id: ctx.workflow.id, run_id: run, cost: "0.75")
      usage!(ctx.site, workflow_id: second.id, run_id: Ecto.UUID.generate(), cost: "0.50")
      usage!(ctx.site, workflow_id: second.id, day: Date.add(ctx.today, -1), cost: "40")
      budget!(ctx.site, period: :day, cap: 20)

      {today, sources} = queries(fn -> Budgets.today(ctx.site.id, ctx.admin) end)

      assert length(tables(sources)) == 3
      assert Decimal.equal?(today.spent, "2.50")
      assert Decimal.equal?(today.spent, Spend.spent(ctx.site.id, :site, :day))
      assert Decimal.equal?(today.day_cap, 20)
      assert today.pct == 12.5
      assert length(today.hours) == 24

      assert [%{id: first_id, runs: 1} = first, %{runs: 1} = second_row] = today.spenders
      assert first_id == ctx.workflow.id and Decimal.equal?(first.cost, "2.00")
      assert Decimal.equal?(second_row.cost, "0.50")
      assert Decimal.equal?(today.rest.cost, 0)
    end

    test "a workflow that spent under a dollar is still where it went", ctx do
      %{workflow: cents} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      usage!(ctx.site, workflow_id: ctx.workflow.id, run_id: Ecto.UUID.generate(), cost: "0.49")
      usage!(ctx.site, workflow_id: cents.id, run_id: Ecto.UUID.generate(), cost: "0.04")

      today = Budgets.today(ctx.site.id, ctx.admin)

      assert [%{id: first_id} = first, %{id: second_id} = second] = today.spenders
      assert first_id == ctx.workflow.id and Decimal.equal?(first.cost, "0.49")
      assert second_id == cents.id and Decimal.equal?(second.cost, "0.04")
      assert Decimal.equal?(today.rest.cost, 0)
    end
  end

  describe "By model" do
    test "splits the month by model, Knowledge, tools, coding agents and evals; their sum is it",
         ctx do
      usage!(ctx.site, provider: "anthropic", model: "claude-haiku-4-5", cost: "3")
      usage!(ctx.site, provider: "anthropic", model: "claude-haiku-4-5", cost: "1")
      usage!(ctx.site, provider: "openai", model: "gpt-4o-mini", cost: "2")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "1")
      # An embed on the answers' own provider is Knowledge's, never that model's.
      usage!(ctx.site, kind: :knowledge, provider: "openai", model: "gpt-4o-mini", cost: "3")
      # A try of a workflow's case asks a model too, and is the evals' cost, not that model's.
      usage!(ctx.site, kind: :eval, provider: "openai", model: "gpt-4o-mini", cost: "2")
      usage!(ctx.other, provider: "openai", model: "gpt-4o-mini", cost: "50")

      {models, sources} = queries(fn -> Budgets.models(ctx.site.id, ctx.admin) end)

      assert length(tables(sources)) == 3
      [haiku, gpt | rest] = models.parts
      assert haiku.jobs == [] and gpt.jobs == []
      assert haiku.key == {:model, "anthropic", nil, "claude-haiku-4-5"} and haiku.calls == 2
      assert Decimal.equal?(haiku.cost, 4) and haiku.share == 33.3
      assert gpt.key == {:model, "openai", nil, "gpt-4o-mini"} and Decimal.equal?(gpt.cost, 2)

      assert [
               %{key: :knowledge, calls: 1} = knowledge,
               tool,
               _agent,
               %{key: :eval, calls: 1} = evals
             ] = rest

      assert Decimal.equal?(knowledge.cost, 3) and knowledge.share == 25.0
      assert tool.kind == :tool and Decimal.equal?(tool.cost, 1)
      assert Decimal.equal?(evals.cost, 2)

      total = Enum.reduce(models.parts, Decimal.new(0), &Decimal.add(&1.cost, &2))
      assert Decimal.equal?(total, Spend.spent(ctx.site.id, :site, :month))
    end

    test "each model names the jobs of the site that use it now, in the same three queries",
         ctx do
      base = [actor: ctx.admin, tenant: ctx.site.id]
      %{provider: provider, models: models} = AI.provider!(AI.stand_in!(), base)
      model = models["stand-in-small"]

      # `provider!/2` gave it the default job; a second one here.
      Generator.generate(Generator.model_job([job: "writing", model_id: model.id] ++ base))

      # A call keeps the provider's kind, never its address (`AI.Call`).
      assert provider.slug != provider.kind
      usage!(ctx.site, provider: provider.kind, model: model.model_id, cost: "3")
      usage!(ctx.site, provider: provider.kind, model: "stand-in-large", cost: "2")
      usage!(ctx.site, provider: "other", model: model.model_id, cost: "1")

      {models, sources} = queries(fn -> Budgets.models(ctx.site.id, ctx.admin) end)
      assert length(tables(sources)) == 3

      assert [
               %{jobs: ["default", "writing"], fallback_of: []},
               %{jobs: [], fallback_of: ["default"]},
               %{jobs: [], fallback_of: []} | _rest
             ] = models.parts

      every =
        Budgets.models(nil, %MishkaCmsCore.Accounts.User{id: Ecto.UUID.generate(), site_id: nil})

      assert Enum.find(every.parts, &(&1[:model] == model.model_id)).jobs == [
               "default",
               "writing"
             ]
    end

    test "names a model's job on a provider of every kind, whatever the provider is called",
         ctx do
      base = [actor: ctx.admin, tenant: ctx.site.id]
      kinds = Enum.map(Plugins.all(:model_providers), &Plugins.key/1)
      jobs = ~w(default fast_cheap writing hardest judge)
      assert length(kinds) == length(jobs)

      for {kind, job} <- Enum.zip(kinds, jobs) do
        address =
          if kind in ~w(local openai_compatible),
            do: [base_url: "http://localhost:11434/v1", wire: :openai_chat],
            else: []

        provider =
          [kind: kind, name: "Desk " <> job]
          |> Kernel.++(address ++ base)
          |> Generator.model_provider()
          |> Generator.generate()

        model =
          [provider_id: provider.id, model_id: "model-" <> job, added_by_hand?: true]
          |> Kernel.++(base)
          |> Generator.model()
          |> Generator.generate()
          |> Generator.conformed()

        Generator.generate(Generator.model_job([job: job, model_id: model.id] ++ base))
        refute provider.slug == provider.kind
        usage!(ctx.site, provider: provider.kind, model: model.model_id, cost: "1")
      end

      %{parts: parts} = Budgets.models(ctx.site.id, ctx.admin)

      for {kind, job} <- Enum.zip(kinds, jobs) do
        assert %{jobs: [^job]} =
                 Enum.find(parts, &(&1.key == {:model, kind, nil, "model-" <> job}))
      end
    end

    test "one model of two providers of a kind is a line for each, with its name; All sites has one",
         ctx do
      base = [actor: ctx.admin, tenant: ctx.site.id]

      [work, home] =
        for name <- ["Work account", "Home account"],
            do:
              [kind: "anthropic", name: name]
              |> Kernel.++(base)
              |> Generator.model_provider()
              |> Generator.generate()

      haiku = [provider: "anthropic", model: "claude-haiku-4-5"]
      usage!(ctx.site, [provider_id: work.id, cost: "3"] ++ haiku)
      usage!(ctx.site, [provider_id: home.id, cost: "2"] ++ haiku)
      usage!(ctx.site, [cost: "1"] ++ haiku)

      {%{parts: parts}, sources} = queries(fn -> Budgets.models(ctx.site.id, ctx.admin) end)
      assert length(tables(sources)) == 3

      lines = for %{kind: :model} = part <- parts, do: {part.provider_name, part.cost}
      assert [{"Work account", three}, {"Home account", two}, {nil, one}] = lines
      assert Enum.map([three, two, one], &Decimal.to_integer(Decimal.round(&1))) == [3, 2, 1]

      for {%{kind: :model} = part, {_name, cost}} <- Enum.zip(parts, lines),
          do: assert(Decimal.equal?(Budgets.model(ctx.site.id, ctx.admin, part.key).rest, cost))

      master = %MishkaCmsCore.Accounts.User{id: Ecto.UUID.generate(), site_id: nil}

      assert [%{key: {:model, _kind, :any, _model} = key, cost: all}] =
               Enum.filter(Budgets.models(nil, master).parts, &(&1.kind == :model))

      assert Decimal.equal?(all, 6) and Decimal.equal?(Budgets.model(nil, master, key).rest, 6)
    end

    test "a model's drawer splits it by project, in three queries", ctx do
      usage!(ctx.site,
        provider: "anthropic",
        model: "claude-haiku-4-5",
        project_id: ctx.workflow.project_id,
        cost: "3"
      )

      usage!(ctx.site, provider: "anthropic", model: "claude-haiku-4-5", cost: "1")

      {model, sources} =
        queries(fn ->
          Budgets.model(ctx.site.id, ctx.admin, {:model, "anthropic", nil, "claude-haiku-4-5"})
        end)

      assert length(tables(sources)) == 3
      assert [%{id: id, cost: cost}] = model.projects
      assert id == ctx.workflow.project_id and Decimal.equal?(cost, 3)
      assert Decimal.equal?(model.rest, 1)
    end

    test "Knowledge's drawer splits what its searches and embeds spent by project", ctx do
      usage!(ctx.site, kind: :knowledge, project_id: ctx.workflow.project_id, cost: "3")
      usage!(ctx.site, kind: :knowledge, cost: "1")
      usage!(ctx.site, project_id: ctx.workflow.project_id, cost: "9")

      knowledge = Budgets.model(ctx.site.id, ctx.admin, :knowledge)
      assert [%{cost: cost}] = knowledge.projects
      assert Decimal.equal?(cost, 3) and Decimal.equal?(knowledge.rest, 1)
    end
  end

  describe "the budget rows" do
    test "read what each budget spent this month, in the one query of their page", ctx do
      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "38.20")
      usage!(ctx.other, workflow_id: ctx.workflow.id, cost: "5")
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 60)
      budget!(ctx.site, cap: 600)

      {page, sources} =
        queries(fn ->
          Budget
          |> Ash.Query.for_read(:rows, %{}, actor: ctx.admin, tenant: ctx.site.id)
          |> Ash.read!(actor: ctx.admin, tenant: ctx.site.id)
        end)

      assert tables(sources) == ["mishka_automation_budgets"]
      assert [row] = page
      assert row.scope == :workflow and row.name == ctx.workflow.name
      assert Decimal.equal?(row.spent, "38.20")

      assert Decimal.equal?(
               row.spent,
               Spend.spent(ctx.site.id, {:workflow, ctx.workflow.id}, :month)
             )
    end
  end
end
