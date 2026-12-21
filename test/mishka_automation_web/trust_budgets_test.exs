# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TrustBudgetsTest do
  @moduledoc """
  The Budgets part of Trust and budgets (#267, #37): This month is the site's spend of its
  budget, with a bar a day against the daily limit and a row for each budget, each On track, Near
  limit or Held as Spend reads it, kept by kind with the chips; Today and By model read the same
  numbers; New budget and Budget of <name> save with the board's toasts, check the amount range,
  the scope rule and who may raise; other pages open the same form through the address; a master
  on All sites reads every site and picks one site to set a budget; a site admin never reads
  another site's; and a call recorded while the page is open moves its numbers live.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{Budget, Spend}
  alias MishkaAutomationWeb.Trust.Budgets.Form
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/trust"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    other = create_site!(name: "shop")
    master = create_user_with_permissions!(["admin:dashboard:*"])
    %{admin: admin, workflow: workflow, other: other, master: master}
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp open(user, path \\ @path) do
    {:ok, view, _html} = live(as(user), path)
    drawn(view)
  end

  defp drawn(view) do
    render_async(view)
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

  defp text(view, selector), do: view |> texts(selector) |> Enum.join(" ")

  defp attrs(view, selector, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
  end

  defp submit(view, values) do
    view |> form("[id^=trust-budget-form] form") |> render_change(%{"form" => values})
    view |> form("[id^=trust-budget-form] form") |> render_submit(%{"form" => values})
  end

  # A workflow picked in the form's search box, as a person picks it.
  defp pick(view, workflow) do
    view
    |> element("[id^=multi-select-trust-budget-form][id$=-workflow_ids]")
    |> render_hook("relation_toggle", %{
      "filter" => "workflow_ids",
      "id" => workflow.id,
      "label" => workflow.name
    })
  end

  defp window?(view, text), do: has_element?(view, "#trust-budget-window", words(text))

  defp toast(view), do: text(view, "[data-role=gervaz-toast]")

  defp settle(view) do
    render(view)
    render(view)
    render_async(view)
    view
  end

  defp workflow_budget!(ctx, cap, spent) do
    usage!(ctx.site, workflow_id: ctx.workflow.id, cost: spent)
    budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: cap)
  end

  describe "This month" do
    test "the site's spend of its budget, each day against the daily limit, the rows by state",
         ctx do
      %{workflow: near} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      %{workflow: held} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      workflow_budget!(ctx, 60, "38.20")
      usage!(ctx.site, workflow_id: near.id, cost: "17")
      budget!(ctx.site, scope: :workflow, scope_id: near.id, cap: 20)
      usage!(ctx.site, workflow_id: held.id, cost: "25")
      budget!(ctx.site, scope: :workflow, scope_id: held.id, cap: 25)
      usage!(ctx.other, workflow_id: ctx.workflow.id, cost: "99")
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 100)

      view = open(ctx.admin, @path <> "?tab=budgets")
      spent = Spend.spent(ctx.site.id, :site, :month)
      assert Decimal.equal?(spent, "80.20")

      assert text(view, "[data-testid=trust-budget-spent]") == "$80.20"
      assert text(view, "[data-testid=trust-budget-cap]") == "of $600"
      assert text(view, "[data-testid=trust-budget-projection]") =~ "for $"
      assert text(view, "[data-testid=trust-budget-limit]") == "daily limit $100"

      assert length(texts(view, "[data-testid=trust-budget-day]")) ==
               Date.days_in_month(Date.utc_today())

      assert attrs(view, "[data-testid=trust-budget-day][data-tone=today]", "data-tone") == [
               "today"
             ]

      states =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=trust-budget-row]")
        |> Enum.map(fn row ->
          {row
           |> LazyHTML.query("[data-testid=trust-budget-name]")
           |> LazyHTML.text()
           |> unmarked()
           |> String.trim(),
           row
           |> LazyHTML.query("[data-testid=trust-budget-amount]")
           |> LazyHTML.text()
           |> unmarked()
           |> String.trim(),
           row
           |> LazyHTML.query("[data-testid=trust-budget-state]")
           |> LazyHTML.text()
           |> unmarked()
           |> String.trim()}
        end)
        |> Enum.sort()

      assert {ctx.workflow.name, "$38.20 / $60", "On track"} in states
      assert {near.name, "$17.00 / $20", "Near limit"} in states
      assert {held.name, "$25.00 / $25", "Held"} in states
      assert length(states) == 3
    end

    test "the chips keep the rows to one kind; a kind with none says the site still covers it",
         ctx do
      workflow_budget!(ctx, 60, "1")
      budget!(ctx.site, scope: :project, scope_id: ctx.workflow.project_id, cap: 200)

      view = open(ctx.admin)
      assert length(texts(view, "[data-testid=trust-budget-row]")) == 2

      view |> element("[data-testid=trust-budget-chip-project]") |> render_click()
      drawn(view)
      assert attrs(view, "[data-testid=trust-budget-row]", "data-kind") == ["project"]

      view |> element("[data-testid=trust-budget-chip-team]") |> render_click()
      drawn(view)
      assert text(view, "[data-testid=trust-budget-empty]") =~ "No budget of this kind"

      assert text(view, "[data-testid=trust-budget-empty]") =~
               "The site budget still covers everything."
    end

    test "a call recorded while the page is open moves the month and its row, with no reload",
         ctx do
      workflow_budget!(ctx, 60, "10")
      view = open(ctx.admin)
      assert text(view, "[data-testid=trust-budget-spent]") == "$10.00"

      follow_spend(ctx.site)
      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "5")
      assert_spend(ctx.site)
      settle(view)

      assert text(view, "[data-testid=trust-budget-spent]") == "$15.00"
      assert text(view, "[data-testid=trust-budget-amount]") == "$15.00 / $60"
    end
  end

  describe "Today and By model" do
    test "Today is today's spend of the daily limit with where it went; By model by model",
         ctx do
      usage!(ctx.site,
        workflow_id: ctx.workflow.id,
        run_id: Ecto.UUID.generate(),
        provider: "anthropic",
        model: "claude-haiku-4-5",
        cost: "14.20"
      )

      budget!(ctx.site, period: :day, cap: 20)
      view = open(ctx.admin)

      view |> element("[data-testid=trust-budget-view-today]") |> render_click()
      drawn(view)
      assert text(view, "[data-testid=trust-today-spent]") == "$14.20"
      assert text(view, "[data-testid=trust-today-cap]") == "of $20.00"
      assert text(view, "[data-testid=trust-today-note]") =~ "71% of the daily limit, with"
      assert length(texts(view, "[data-testid=trust-today-hour]")) == 24
      assert text(view, "[data-testid=trust-today-spender]") =~ ctx.workflow.name
      assert text(view, "[data-testid=trust-today-spender]") =~ "1 run"

      view |> element("[data-testid=trust-budget-view-model]") |> render_click()
      drawn(view)
      [row | _rest] = texts(view, "[data-testid=trust-model]")
      assert row =~ "1 call" and row =~ "100%" and row =~ "$14.20"

      view |> element("[data-testid=trust-model]:first-child") |> render_click()
      drawn(view)
      assert has_element?(view, "#trust-model-drawer [data-testid=trust-model-projects]")
    end
  end

  describe "New budget" do
    test "saves a workflow's budget with the board's toast; a second save changes it", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      assert window?(view, "New budget")
      pick(view, ctx.workflow)

      submit(view, %{
        "scope" => "workflow",
        "workflow_ids" => [ctx.workflow.id],
        "amount" => "35",
        "period" => "month",
        "warn_at" => "80"
      })

      assert toast(view) =~ "A budget of $35.00 a month is set for #{ctx.workflow.name}."
      settle(view)
      assert text(view, "[data-testid=trust-budget-amount]") == "$0.00 / $35"

      view |> element("[data-testid=trust-budget-new]") |> render_click()
      pick(view, ctx.workflow)

      submit(view, %{
        "scope" => "workflow",
        "workflow_ids" => [ctx.workflow.id],
        "amount" => "50",
        "period" => "month",
        "warn_at" => "80"
      })

      assert toast(view) =~
               "There was a budget for #{ctx.workflow.name} already. It is $50.00 now."

      assert has_element?(view, "[data-role=gervaz-toast][data-tone=info]")
    end

    test "the amount's range and the scope's pick are checked; nothing is saved", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()

      html = submit(view, %{"scope" => "workflow", "amount" => "0", "period" => "month"})
      assert unmarked(html) =~ "At least 1 USD."
      assert unmarked(html) =~ "Pick a workflow."
      assert unmarked(html) =~ "One field needs a look. Nothing was saved."

      html =
        submit(view, %{
          "scope" => "project",
          "amount" => "5001",
          "period" => "month"
        })

      assert unmarked(html) =~ "At most 5000 USD."
      assert unmarked(html) =~ "Pick a project."
      assert Budget |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
    end

    test "the site budget is set from Change the site budget, then changed with its toast", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-site-change]") |> render_click()

      submit(view, %{"scope" => "site", "amount" => "700", "period" => "month", "warn_at" => "80"})

      assert toast(view) =~ "The site budget is $700.00 a month."
      settle(view)
      assert text(view, "[data-testid=trust-budget-cap]") == "of $700"

      view |> element("[data-testid=trust-budget-site-change]") |> render_click()
      assert window?(view, "Budget of The site")
      submit(view, %{"amount" => "750", "warn_at" => "80"})
      assert toast(view) =~ "The budget of the site is $750.00 a month."
    end
  end

  describe "Budget of <name>" do
    test "a row opens its budget; raising a held one lifts its hold", ctx do
      budget = workflow_budget!(ctx, 25, "25")
      view = open(ctx.admin)

      view
      |> element("[data-testid=trust-budget-row] button[title='Change this budget']")
      |> render_click()

      assert window?(view, "Budget of #{ctx.workflow.name}")
      assert window?(view, "It has spent $25.00 so far this month.")

      submit(view, %{"amount" => "40", "warn_at" => "80"})
      assert toast(view) =~ "#{ctx.workflow.name} has $40.00 now. Its budget hold is lifted."
      settle(view)
      assert attrs(view, "[data-testid=trust-budget-row]", "data-state") == ["on_track"]

      assert Decimal.equal?(
               Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false).cap,
               40
             )
    end

    test "a person who may not raise a budget is told who may, and nothing changes", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      budget = budget!(ctx.site, scope: :person, scope_id: owner.id, cap: 40)

      view = open(owner, Form.path(budget: budget.id))
      submit(view, %{"amount" => "80", "warn_at" => "80"})

      assert unmarked(render(view)) =~
               "A budget is raised only by the owner of the level above it"

      assert Decimal.equal?(
               Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false).cap,
               40
             )

      submit(view, %{"amount" => "20", "warn_at" => "80"})
      assert toast(view) =~ "The budget of"

      assert Decimal.equal?(
               Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false).cap,
               20
             )
    end

    test "a site admin never opens another site's budget", ctx do
      there = budget!(ctx.other, cap: 300)
      view = open(ctx.admin, Form.path(budget: there.id))
      refute has_element?(view, "#trust-budget-window [id^=trust-budget-form]")
      assert toast(view) =~ "This budget is not here any more."
    end
  end

  describe "other pages open the same form" do
    test "One workflow's Trust tab and a person's Usage this month link to it", ctx do
      workflow_page =
        open(ctx.admin, MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id, "trust"))

      assert has_element?(
               workflow_page,
               ~s([data-testid=trust-change-budget][href="#{Form.path(workflows: [ctx.workflow.id])}"])
             )

      person_page = open(ctx.admin, MishkaAutomationWeb.Routes.person_path(ctx.admin.id))

      assert has_element?(
               person_page,
               ~s([data-testid=person-usage-change][href="#{Form.path(person: ctx.admin.id)}"])
             )
    end

    test "Workflows' selection bar names its workflows, a person page its person", ctx do
      view = open(ctx.admin, Form.path(workflows: [ctx.workflow.id]))
      assert window?(view, "New budget")
      assert window?(view, ctx.workflow.name)

      person =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      view = open(ctx.admin, Form.path(person: person.id))

      submit(view, %{
        "scope" => "person",
        "person_id" => person.id,
        "amount" => "12",
        "period" => "month",
        "warn_at" => "80"
      })

      assert toast(view) =~ "A budget of $12.00 a month is set for"
    end
  end

  describe "a master" do
    test "on All sites reads every site together, and picks one site to set a budget", ctx do
      usage!(ctx.site, cost: "2")
      usage!(ctx.other, cost: "3")
      view = open(ctx.master)
      assert has_element?(view, "[data-testid=trust-budget-every-site]")
      refute has_element?(view, "[data-testid=trust-budget-site-change]")

      view |> element("[data-testid=trust-budget-new]") |> render_click()
      html = submit(view, %{"scope" => "site", "amount" => "10", "period" => "month"})
      assert unmarked(html) =~ "Pick a site."

      :ok = AdminSite.keep(ctx.master, ctx.other.id)
      view = open(ctx.master)
      assert text(view, "[data-testid=trust-budget-spent]") == "$3.00"
      view |> element("[data-testid=trust-budget-site-change]") |> render_click()
      submit(view, %{"scope" => "site", "amount" => "90", "period" => "month", "warn_at" => "80"})
      assert toast(view) =~ "The site budget is $90.00 a month."

      assert [%{cap: cap}] =
               Budget
               |> Ash.Query.filter(scope == :site)
               |> Ash.read!(tenant: ctx.other.id, authorize?: false)

      assert Decimal.equal?(cap, 90)
    end
  end

  describe "another extension's block" do
    test "shows under Budgets with the page's context", ctx do
      :ok =
        plug_in(
          MishkaCmsCoreWeb.Live.Admin.PageParts.event(),
          MishkaAutomation.Test.Hooks.TrustBlocks
        )

      view = open(ctx.admin)

      assert has_element?(
               view,
               "[data-testid=trust-blocks] [data-testid=test-carbon-block]",
               "Carbon for #{ctx.site.id}"
             )
    end

    test "draws nothing when no extension adds one", ctx do
      refute has_element?(open(ctx.admin), "[data-testid=trust-blocks]")
    end
  end
end
