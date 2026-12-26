# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.BudgetTest do
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.{Budget, Spend}
  alias MishkaAutomation.Dev.Generator

  @workflow "admin:dashboard:automation:workflow"
  @project "admin:dashboard:automation:project"
  @draft %{
    "meta" => %{"name" => "Digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ]
  }

  defmodule Heard do
    @moduledoc false
    def call(data) do
      send(:persistent_term.get({__MODULE__, :test}), {:budget_heard, data})
      {:reply, data}
    end
  end

  setup do
    site = create_site!()
    owner = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    publisher = create_user_with_permissions!([@workflow, @project], site_id: site.id)
    maker = create_user_with_permissions!([@workflow], site_id: site.id)

    project =
      MishkaAutomation.create_project!(%{name: "Content"}, actor: publisher, tenant: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: maker.id, role: :editor},
      actor: publisher,
      tenant: site.id
    )

    workflow =
      MishkaAutomation.create_workflow!(
        %{project_id: project.id, draft: @draft, owner_id: maker.id},
        actor: publisher,
        tenant: site.id
      )

    %{
      site: site,
      owner: owner,
      publisher: publisher,
      maker: maker,
      project: project,
      workflow: workflow
    }
  end

  defp set(ctx, actor, opts),
    do:
      opts
      |> Keyword.merge(actor: actor, tenant: ctx.site.id)
      |> Generator.budget()
      |> Generator.generate()

  defp try_set(ctx, actor, attrs),
    do: MishkaAutomation.set_budget(Map.new(attrs), actor: actor, tenant: ctx.site.id)

  defp change(ctx, budget, actor, attrs),
    do: MishkaAutomation.change_budget(budget, Map.new(attrs), actor: actor, tenant: ctx.site.id)

  defp refusal(%Ash.Error.Forbidden{} = error), do: Exception.message(error)

  test "the site's owner sets a site budget; it is one for each period", ctx do
    month = set(ctx, ctx.owner, cap: Decimal.new(600))
    day = set(ctx, ctx.owner, period: :day, cap: Decimal.new(20))
    assert month.set_by_id == ctx.owner.id
    assert {month.period, day.period} == {:month, :day}

    assert {:error, %Ash.Error.Invalid{}} = try_set(ctx, ctx.owner, scope: :site, cap: 1)
  end

  test "a workflow's budget is set and raised by its project's publisher, not its own owner",
       ctx do
    assert {:error, refused} =
             try_set(ctx, ctx.maker, scope: :workflow, scope_id: ctx.workflow.id, cap: 50)

    assert refusal(refused) =~ "Only the owner of the level above sets this budget"

    budget =
      set(ctx, ctx.publisher, scope: :workflow, scope_id: ctx.workflow.id, cap: Decimal.new(50))

    assert {:error, refused} = change(ctx, budget, ctx.maker, cap: 80)
    assert refusal(refused) =~ "A budget is raised only by the owner of the level above it"

    assert {:ok, lower} = change(ctx, budget, ctx.maker, cap: 30, warn_at: 90)
    assert Decimal.equal?(lower.cap, 30)
    assert lower.set_by_id == ctx.maker.id

    assert {:ok, raised} = change(ctx, lower, ctx.publisher, cap: 120)
    assert Decimal.equal?(raised.cap, 120)
  end

  test "a project's budget is raised by the site's owner; its publisher may only lower it", ctx do
    assert {:error, %Ash.Error.Forbidden{}} =
             try_set(ctx, ctx.publisher, scope: :project, scope_id: ctx.project.id, cap: 200)

    budget = set(ctx, ctx.owner, scope: :project, scope_id: ctx.project.id, cap: Decimal.new(200))

    assert {:error, %Ash.Error.Forbidden{}} = change(ctx, budget, ctx.publisher, cap: 300)
    assert {:ok, _lower} = change(ctx, budget, ctx.publisher, cap: 150)
    assert {:ok, _raised} = change(ctx, budget, ctx.owner, cap: 400)
  end

  test "a person lowers their own budget, never raises it", ctx do
    budget = set(ctx, ctx.owner, scope: :person, scope_id: ctx.maker.id, cap: Decimal.new(40))

    assert {:error, %Ash.Error.Forbidden{}} = change(ctx, budget, ctx.maker, cap: 41)
    assert {:ok, _lower} = change(ctx, budget, ctx.maker, cap: 10)
    assert {:error, %Ash.Error.Forbidden{}} = change(ctx, budget, ctx.publisher, cap: 5)
  end

  test "a budget names what it is for, on its own site", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!([@workflow], site_id: other.id)

    assert {:error, %Ash.Error.Invalid{}} = try_set(ctx, ctx.owner, scope: :workflow, cap: 5)

    assert {:error, %Ash.Error.Invalid{}} =
             try_set(ctx, ctx.owner, scope: :site, scope_id: ctx.workflow.id, cap: 5)

    assert {:error, %Ash.Error.Invalid{}} =
             try_set(ctx, ctx.owner, scope: :person, scope_id: stranger.id, cap: 5)

    assert {:error, %Ash.Error.Invalid{}} =
             try_set(ctx, ctx.owner, scope: :workflow, scope_id: Ecto.UUID.generate(), cap: 5)
  end

  test "a budget is for a team of this site alone, for the site's owner and a master", ctx do
    master = create_user_with_permissions!(["admin:dashboard:automation:*"])
    team = team!(ctx.site)
    theirs = team!(create_site!())

    refusals = [
      try_set(ctx, ctx.owner, scope: :team, scope_id: theirs.id, cap: 5),
      try_set(ctx, ctx.owner, scope: :team, cap: 5),
      MishkaAutomation.master_set_budget(
        %{site_id: ctx.site.id, scope: :team, scope_id: theirs.id, period: :month, cap: 5},
        actor: master
      )
    ]

    for refused <- refusals, do: assert({:error, %{errors: [%{field: :scope_id}]}} = refused)
    assert %{scope: :team} = set(ctx, ctx.owner, scope: :team, scope_id: team.id, period: :day)
  end

  # A team with no lead, whose own month budget it was made with.
  defp team!(site) do
    owner = create_user_with_permissions!(["*"], site_id: site.id)

    [lead_name: nil, actor: owner, tenant: site.id]
    |> Generator.bot_team()
    |> Generator.generate()
  end

  test "a site admin never reads or changes another site's budgets; a master names the site",
       ctx do
    other = create_site!()

    theirs_owner =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    theirs = budget!(other, actor: theirs_owner, cap: 9)
    ours = set(ctx, ctx.owner, cap: Decimal.new(10))

    assert [%Budget{id: id}] =
             MishkaAutomation.list_budgets!(actor: ctx.owner, tenant: ctx.site.id)

    assert id == ours.id
    assert [] = MishkaAutomation.list_budgets!(actor: ctx.owner, tenant: other.id)
    assert {:error, _refused} = change(ctx, theirs, ctx.owner, cap: 1)

    master = create_user_with_permissions!(["admin:dashboard:automation:*"])

    made =
      MishkaAutomation.master_set_budget!(
        %{site_id: other.id, scope: :site, period: :day, cap: 3},
        actor: master
      )

    assert made.site_id == other.id

    assert {:ok, raised} =
             made
             |> Ash.Resource.put_metadata(:tenant, nil)
             |> MishkaAutomation.master_change_budget(%{cap: 30}, actor: master)

    assert Decimal.equal?(raised.cap, 30)
  end

  test "a person without Automation's workflow area sets nothing", ctx do
    nobody = create_user!(site_id: ctx.site.id)
    assert {:error, %Ash.Error.Forbidden{}} = try_set(ctx, nobody, scope: :site, cap: 5)
  end

  test "applies/1 is every budget a call counts against, in one read", ctx do
    %{id: team_id} = team!(ctx.site)
    site = set(ctx, ctx.owner, cap: Decimal.new(600))
    day = set(ctx, ctx.owner, period: :day, cap: Decimal.new(20))

    project =
      set(ctx, ctx.owner, scope: :project, scope_id: ctx.project.id, cap: Decimal.new(200))

    person = set(ctx, ctx.owner, scope: :person, scope_id: ctx.maker.id, cap: Decimal.new(40))

    # A team is made with its own (#58).
    [team] =
      Budget
      |> Ash.Query.filter(scope == :team)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    _elsewhere =
      set(ctx, ctx.owner, scope: :person, scope_id: ctx.publisher.id, cap: Decimal.new(5))

    {applies, tables} =
      queries(fn ->
        Spend.applies(%{
          site_id: ctx.site.id,
          workflow_id: ctx.workflow.id,
          project_id: ctx.project.id,
          person_id: ctx.maker.id,
          team_id: team_id
        })
      end)

    assert tables == ["mishka_automation_budgets"]

    assert MapSet.new(applies, & &1.id) ==
             MapSet.new([site.id, day.id, project.id, person.id, team.id])

    assert [_site, _day] = Spend.applies(%{site_id: ctx.site.id})
  end

  test "spent/2 is what each budget spent in its own period, in one read", ctx do
    today = Spend.today(ctx.site.id)
    yesterday = Date.add(today, -1)
    month = set(ctx, ctx.owner, cap: Decimal.new(600))
    day = set(ctx, ctx.owner, period: :day, cap: Decimal.new(20))
    flow = set(ctx, ctx.owner, scope: :workflow, scope_id: ctx.workflow.id, cap: Decimal.new(9))
    person = set(ctx, ctx.owner, scope: :person, scope_id: ctx.maker.id, cap: Decimal.new(9))

    usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "1.50", day: today)
    usage!(ctx.site, workflow_id: ctx.workflow.id, person_id: ctx.maker.id, cost: "2.00")

    if yesterday.month == today.month,
      do: usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "4.00", day: yesterday)

    before_month = Date.add(Date.beginning_of_month(today), -1)
    usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "100.00", day: before_month)

    other = create_site!()
    usage!(other, workflow_id: ctx.workflow.id, cost: "50.00")

    {spent, tables} = queries(fn -> Spend.spent(ctx.site.id, [month, day, flow, person]) end)

    assert tables == ["mishka_automation_usage_days"]
    earlier = if yesterday.month == today.month, do: "4.00", else: "0"

    assert Decimal.equal?(spent[month.id], Decimal.add("3.50", earlier))
    assert Decimal.equal?(spent[day.id], "3.50")
    assert Decimal.equal?(spent[flow.id], Decimal.add("3.50", earlier))
    assert Decimal.equal?(spent[person.id], "2.00")
    assert {%{}, []} = queries(fn -> Spend.spent(ctx.site.id, []) end)
  end

  test "a budget set or changed fires the core's resource events", ctx do
    :persistent_term.put({Heard, :test}, self())
    on_exit(fn -> :persistent_term.erase({Heard, :test}) end)

    for event <- ["automation:budget:after_set", "automation:budget:after_change"],
        do: plug_in(event, Heard)

    budget = set(ctx, ctx.owner, cap: Decimal.new(50))
    id = budget.id
    assert_receive {:budget_heard, %Budget{id: ^id, cap: cap}}
    assert Decimal.equal?(cap, 50)

    {:ok, _changed} = change(ctx, budget, ctx.owner, cap: Decimal.new(60))
    assert_receive {:budget_heard, %Budget{id: ^id, cap: cap}}
    assert Decimal.equal?(cap, 60)
    refute_received {:budget_heard, _}
  end
end
