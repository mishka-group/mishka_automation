# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunCostsPageTest do
  @moduledoc """
  What a run cost on One run, Runs and Workflows (#266), read from its usage rows: a step's Cost
  tab with its calls, the run's cost and "Budget for this run" in Facts, "The cheaper model was
  used", and the two lists' columns, each for a site admin and for a master; the amounts move as a
  call is kept; a model with no known price says so; another site's cost is never read; and the
  lists cost no query for each row.
  """
  # serve_localhost!/1 caches the master site for the node; the step types are a global event's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun, Workflow}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomationWeb.Run.{Page, Parts}
  alias MishkaCmsCore.Accounts.AdminSite
  alias Phoenix.LiveView.AsyncResult

  @runs "/admin/dashboard/automation/runs"
  @workflows "/admin/dashboard/automation/workflows"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()

    workflow = workflow!(ctx)
    %{workflow: workflow, run: run!(ctx, workflow)}
  end

  defp workflow!(ctx) do
    steps =
      for id <- ["a", "b"],
          do: %{
            "id" => id,
            "type" => "test.work",
            "name" => "Step " <> id,
            "group" => id,
            "retry" => %{"max_attempts" => 1}
          }

    published_workflow!(
      %{
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => "Costs"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
          "steps" => steps,
          "pipes" => [%{"from" => "a", "to" => "b"}]
        }
      },
      opts(ctx)
    )
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp step_run(run, step_id) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == ^step_id)
    |> Ash.read_one!(authorize?: false, tenant: run.site_id)
  end

  defp call!(ctx, run, step_id, attrs \\ []) do
    [
      run_id: run.id,
      step_run_id: step_run(run, step_id).id,
      workflow_id: run.workflow_id,
      provider: "stand",
      model: "small",
      tokens_in: 100,
      tokens_out: 20,
      cache_read: 300,
      cost: "0.02"
    ]
    |> Keyword.merge(attrs)
    |> then(&usage!(ctx.site, &1))
  end

  defp ai!(run, step_id, type) do
    ai = &Map.put(&1, "type", if(&1["id"] == step_id, do: type, else: &1["type"]))
    %{definition: definition} = Ash.load!(run, :version, authorize?: false).version

    Ash.Seed.update!(run, %{
      definition: Map.update!(definition, "steps", fn s -> Enum.map(s, ai) end)
    })
  end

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

  defp text(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

  test "a step's Cost tab adds up its calls, for a site admin and a master", ctx do
    run = ai!(ctx.run, "a", "ai.generate")
    call!(ctx, run, "a")
    call!(ctx, run, "a", cost: "0.03", model: "large")
    call!(ctx, run, "b", cost: "1.00")
    budget!(ctx.site, cap: 50)

    for user <- [ctx.admin, master!(ctx)] do
      view = open(user, "#{@runs}/#{run.id}?step=a&tab=cost")

      assert text(view, "[data-testid=run-cost-model]") =~
               ~r/Model calls 2 800 in · 40 out · cache 75%/

      assert text(view, "[data-testid=run-cost-tools]") =~ "Tool calls 0 through the hub"
      assert text(view, "[data-testid=run-cost-tries]") =~ "Attempts 1 no retry"
      assert text(view, "[data-testid=run-cost-cost]") =~ "$0.050 of $1.050 for the run"
      assert text(view, "[data-testid=run-record-cost]") == "$0.050"

      rows =
        view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=run-call]")

      assert Enum.count(rows) == 2
      assert rows |> LazyHTML.text() |> unmarked() =~ "Call 1"

      assert text(view, "[data-testid=run-budget-spent]") == "$1.050 spent"
      assert text(view, "[data-testid=run-budget-limit]") == "stops at $50.00"
      assert text(view, "[data-testid=run-finished-text]") =~ ~r/^It took .+ and cost \$1\.050\./
      refute has_element?(view, "[data-role=sample]")

      view |> element("[data-testid=run-lane-pick-b]") |> render_click()
      render_async(view)
      assert text(view, "[data-testid=run-cost-cost]") =~ "$1.000"
      refute has_element?(view, "[data-testid=run-calls]")
    end
  end

  test "a call kept while the page is open moves its amounts; another run's does not", ctx do
    run = ai!(ctx.run, "a", "ai.generate")
    other = run!(ctx, ctx.workflow)
    view = open(ctx.admin, "#{@runs}/#{run.id}?step=a&tab=cost")

    assert has_element?(view, "[data-testid=run-calls-none]")
    assert text(view, "[data-testid=run-budget-spent]") == "$0.000 spent"
    assert text(view, "[data-testid=run-budget-limit]") == "no limit set"

    call!(ctx, other, "a", cost: "5.00")
    call!(ctx, run, "a", cost: "0.25")
    render_async(view)

    assert text(view, "[data-testid=run-budget-spent]") == "$0.250 spent"
    assert text(view, "[data-testid=run-cost-cost]") =~ "$0.250"
    assert has_element?(view, "[data-testid=run-call]")
    assert has_element?(view, "[data-testid=run-call-at]", ~r/\d\d:\d\d/)
    refute has_element?(view, "[data-testid=run-calls-none]")
  end

  test "a model with no known price reads no price, on every page", ctx do
    run = ai!(ctx.run, "a", "ai.generate")
    call!(ctx, run, "a", cost: nil, provider: "nobody", model: "unknown-model")

    view = open(ctx.admin, "#{@runs}/#{run.id}?step=a&tab=cost")
    assert text(view, "[data-testid=run-cost-cost]") =~ "no price"
    assert text(view, "[data-testid=run-call-cost]") == "no price"
    assert text(view, "[data-testid=run-budget-spent]") == "no price"

    assert text(view, "[data-testid=run-finished-text]") =~
             ~r/^It took .+ and its cost is not known\./

    assert ctx.admin |> open(@runs) |> text("[data-testid=run-cost]") =~ "no price"
    assert ctx.admin |> open(@workflows) |> text("[data-testid=workflow-cost]") =~ "no price"
  end

  test "the calls past the first twenty show on Show more calls", ctx do
    run = ai!(ctx.run, "a", "ai.agent")
    for turn <- 1..23, do: call!(ctx, run, "a", turn: turn, cost: "0.01")

    view = open(ctx.admin, "#{@runs}/#{run.id}?step=a&tab=cost")

    count = fn ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=run-call]")
      |> Enum.count()
    end

    assert count.() == 20
    view |> element("[data-testid=run-calls-more]") |> render_click()
    render_async(view)
    assert count.() == 23
    assert has_element?(view, "[data-testid=run-call-name]", words("Turn 23"))
    refute has_element?(view, "[data-testid=run-calls-more]")
  end

  test "a run that goes on says what it cost so far and where its tightest budget stops it",
       ctx do
    call!(ctx, ctx.run, "a", cost: "0.10", workflow_id: ctx.workflow.id)
    budget!(ctx.site, cap: 100)
    budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: "0.50")
    Ash.Seed.update!(ctx.run, %{state: :running, finished_at: nil, current_step_id: "b"})

    view = open(ctx.admin, "#{@runs}/#{ctx.run.id}")
    assert text(view, "[data-testid=run-cost-so-far]") == "$0.100"
    assert text(view, "[data-testid=run-tokens-so-far]") == "420"
    assert text(view, "[data-testid=run-budget-limit]") == "stops at $0.50"
  end

  test "the budget a run counts to is the one with the least room left, whatever its share spent",
       ctx do
    call!(ctx, ctx.run, "a", cost: "0.10", workflow_id: ctx.workflow.id)
    project = [scope: :project, scope_id: ctx.project.id]
    usage!(ctx.site, cost: "54.62", project_id: ctx.project.id)
    budget!(ctx.site, project ++ [cap: 100])
    budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, period: :day, cap: 5)

    for user <- [ctx.admin, master!(ctx)] do
      view = open(user, "#{@runs}/#{ctx.run.id}")
      assert text(view, "[data-testid=run-budget-limit]") == "stops at $5.00"
      assert has_element?(view, "[data-testid=run-budget-limit][title*='budget of the day']")
    end

    budget!(ctx.site, cap: 500, per_run: "0.50")
    view = open(ctx.admin, "#{@runs}/#{ctx.run.id}")
    assert text(view, "[data-testid=run-budget-limit]") == "stops at $0.50"
    assert has_element?(view, "[data-testid=run-budget-limit][title*='budget of the month']")
  end

  test "Facts say the cheaper model was used, with the reason its step kept", ctx do
    said = "The cheaper model was used: the site's budget is at 85%."
    call!(ctx, ctx.run, "a", fell_back: true)

    ctx.run
    |> step_run("a")
    |> Ash.Seed.update!(%{
      output: %{"fell_back" => %{"from" => "large", "why" => "budget", "said" => said}}
    })

    view = open(ctx.admin, "#{@runs}/#{ctx.run.id}")
    assert has_element?(view, "[data-testid=run-cheaper-line]", said)

    clean = run!(ctx, ctx.workflow)
    view = open(ctx.admin, "#{@runs}/#{clean.id}")
    refute has_element?(view, "[data-testid=run-cheaper]")
  end

  test "Runs and Workflows say what a run cost, for a site admin and a master", ctx do
    second = run!(ctx, ctx.workflow)
    call!(ctx, ctx.run, "a", cost: "0.30")
    call!(ctx, second, "a", cost: "0.10")

    for user <- [ctx.admin, master!(ctx)] do
      runs = open(user, @runs)

      costs = fn number ->
        text(
          runs,
          "#runs-row-none, [data-testid=run-row]:has(a[href$='#{number}']) [data-testid=run-cost]"
        )
      end

      assert costs.(ctx.run.id) =~ "$0.30"
      assert costs.(second.id) =~ "$0.10"
      refute has_element?(runs, "[data-testid=cost-sample]")

      assert user |> open(@workflows) |> text("[data-testid=workflow-cost]") =~ "$0.20"
      page = open(user, "#{@workflows}/#{ctx.workflow.id}")
      assert text(page, "[data-testid=activity-cost]") =~ "$0.20"
      assert text(page, "[data-testid=fact-budget]") =~ "$0.40, no budget set"
    end
  end

  test "a sandbox run and a held call say why they cost nothing", ctx do
    run = ai!(ctx.run, "a", "ai.generate")
    run |> step_run("a") |> Ash.Seed.update!(%{recorded: true})
    view = open(ctx.admin, "#{@runs}/#{run.id}?step=a&tab=cost")
    assert has_element?(view, "[data-testid=run-calls-sandbox]", "No model was called")

    run
    |> step_run("a")
    |> Ash.Seed.update!(%{recorded: false, state: :failed, error: "Held: the site is spent."})

    view = open(ctx.admin, "#{@runs}/#{run.id}?step=a&tab=cost")
    assert has_element?(view, "[data-testid=run-calls-held]", "the site is spent.")
  end

  test "a failed read of the tab or of the budget says so, with Try again", ctx do
    failed = AsyncResult.failed(AsyncResult.loading(), :down)
    run = Ash.load!(ctx.run, [:cost, :unpriced_calls], authorize?: false)

    tab = render_component(&Parts.cost/1, record: %{cost: failed, cost_panels: []})
    assert tab =~ "panel-cost-error" and tab =~ "panel-cost-retry"
    refute tab =~ "run-cost-cost"

    facts = render_component(&Parts.facts/1, facts: [], run: run, budget: failed)
    assert facts =~ "panel-budget-error" and facts =~ "panel-budget-retry"
  end

  test "another site's admin reads no cost of the run, its step or its budget", ctx do
    call!(ctx, ctx.run, "a")
    other = create_site!(name: "shop")
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:error, :not_found} = Page.read(ctx.run.id, stranger)
    run = Ash.load!(ctx.run, [:cost, :workflow], authorize?: false)
    assert {:error, _refused} = SpendPage.step(run, "a", "ai.generate", stranger, 20)
    assert {:error, _refused} = SpendPage.run_budget(run, stranger)
    assert {:error, _refused} = SpendPage.workflow_month(ctx.workflow, stranger)
  end

  test "the lists and One run read their costs with the rows, and the tab in two queries", ctx do
    {:ok, before} = with_queries(fn -> runs(ctx) end)
    for _more <- 1..3, do: run!(ctx, ctx.workflow)
    call!(ctx, ctx.run, "a")
    {:ok, more} = with_queries(fn -> runs(ctx) end)
    assert more == before
    refute "mishka_automation_usages" in more

    {_rows, lanes} =
      queries(fn ->
        Workflow |> Ash.Query.load(Lanes.loads()) |> Ash.read!(opts(ctx))
      end)

    refute "mishka_automation_usages" in lanes

    {{:ok, run}, page} = queries(fn -> Page.read(ctx.run.id, ctx.admin) end)
    refute "mishka_automation_usages" in page
    assert Decimal.equal?(run.cost, Decimal.new("0.02"))

    {{:ok, _sums}, tab} =
      queries(fn -> SpendPage.step(run, "a", "ai.generate", ctx.admin, 20) end)

    assert tab == ["mishka_automation_usages", "mishka_automation_usages"]

    {{:ok, _agent}, turns} =
      queries(fn -> SpendPage.step(run, "a", "ai.agent", ctx.admin, 20) end)

    assert [_, _, _] = turns

    budget!(ctx.site, cap: 10)
    {{:ok, %{cap: _cap}}, budget} = queries(fn -> SpendPage.run_budget(run, ctx.admin) end)
    assert [_, _] = budget
  end

  defp with_queries(fun) do
    {_result, queries} = queries(fun)
    {:ok, queries}
  end

  defp runs(ctx),
    do: Run |> Ash.Query.load(RunList.loads(ctx.admin)) |> Ash.read!(opts(ctx))
end
