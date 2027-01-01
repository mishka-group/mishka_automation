# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SpendPagesTest do
  @moduledoc """
  Spend on People, one person, the Overview and the Control room (#268): every number is read from
  the day lines and the budgets of a generated month, never a sample; a person with no usage and
  a site with no budget say so; a site admin reads their own site, a master the site picked or
  every site; one site never counts another's; a reader who may not read usage sees no number;
  and a call recorded while a page is open moves its numbers live.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{People, RunEvent, Spend}
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomationWeb.Control.Page, as: ControlPage
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index
  alias MishkaAutomationWeb.Live.Admin.Dashboard.People.Index, as: PeopleIndex
  alias MishkaAutomationWeb.Live.Admin.Dashboard.People.Show, as: PeopleShow
  alias MishkaAutomationWeb.People.Page, as: PeoplePage
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @people "/admin/dashboard/automation/people"
  @overview "/admin/dashboard/automation"
  @control "/admin/dashboard/automation/control"
  @workflow "admin:dashboard:automation:workflow"
  @project "admin:dashboard:automation:project"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    other = create_site!(name: "shop")
    master = create_user_with_permissions!(["admin:dashboard:*"])

    %{
      admin: admin,
      workflow: workflow,
      other: other,
      master: master,
      today: Spend.today(site.id)
    }
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp open(user, path) do
    {:ok, view, _html} = live(as(user), path)
    settled(view)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  defp text(view, selector),
    do: view |> texts(selector) |> Enum.join(" ") |> String.replace(~r/\s+/, " ")

  defp row_of(view, user) do
    name = People.display(user.email)

    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=people-row]")
    |> Enum.find(&(&1 |> LazyHTML.text() |> unmarked() |> String.contains?(name)))
    |> LazyHTML.query("[data-testid=people-spend]")
    |> LazyHTML.text()
    |> unmarked()
    |> String.trim()
  end

  defp heights(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=person-usage] [data-role=day]")
    |> Enum.map(fn day ->
      [style] = LazyHTML.attribute(day, "style")
      [_all, px] = Regex.run(~r/height: (\d+)px/, style)
      String.to_integer(px)
    end)
  end

  # The colour of each budget bar that has something to show.
  defp bars(view) do
    for bar <-
          view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query("[data-role=budget-bar]"),
        [style] = LazyHTML.attribute(bar, "style"),
        not (style =~ ~r/width: 0(\.0)?%/),
        [class] = LazyHTML.attribute(bar, "class"),
        do: class |> String.split() |> Enum.find(&String.starts_with?(&1, "bg-"))
  end

  defp person!(site), do: create_user_with_permissions!([@workflow], site_id: site.id)

  defp month_start(ctx), do: Date.beginning_of_month(ctx.today)

  test "a model with no known price reads no price on every page of spend, never $0", ctx do
    person = person!(ctx.site)
    usage!(ctx.site, provider: "nobody", model: "unknown", person_id: person.id)

    home = open(ctx.admin, "/admin/dashboard/automation")
    assert text(home, "[data-testid=overview-fuel-spent]") == "no price"
    assert text(home, "[data-testid=overview-fuel-projected]") == "projected n/a"
    assert text(home, "[data-testid=overview-fuel-model]") =~ "no price"
    assert text(home, "[data-testid=overview-band-spend]") =~ "no price"

    assert ctx.admin |> open(@control) |> text("[data-testid=control-vital-spend]") =~ "no price"

    assert ctx.admin |> open("/admin/dashboard/automation/people") |> row_of(person) ==
             "no price · no limit set"

    view = open(ctx.admin, "/admin/dashboard/automation/people/#{person.id}")
    assert text(view, "[data-testid=person-stat-spend]") =~ "no price"
    assert text(view, "[data-testid=person-usage]") =~ "no price this month"
  end

  describe "People" do
    test "the Spend column is each person's month against their budget, read with the people",
         ctx do
      spender = person!(ctx.site)
      quiet = person!(ctx.site)

      usage!(ctx.site, person_id: spender.id, cost: "10.40")
      usage!(ctx.site, person_id: spender.id, kind: :tool, tool: "web.fetch", cost: "2")
      usage!(ctx.site, person_id: spender.id, day: Date.add(month_start(ctx), -1), cost: "50")
      usage!(ctx.other, person_id: spender.id, cost: "99")
      budget!(ctx.site, scope: :person, scope_id: spender.id, cap: 40)

      for person <- [spender, quiet] do
        MishkaAutomation.People.AccessForm
        |> Ash.Changeset.for_create(
          :save,
          %{user_id: person.id, project_id: ctx.workflow.project_id, role: :runner},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.create!()
      end

      view = open(ctx.admin, @people)
      html = render(view)
      assert html =~ "Runs started" and html =~ "Spend this month"
      refute html =~ "Runs this month"
      assert row_of(view, spender) == "$12.40 of $40"
      assert row_of(view, quiet) == "$0.00 · no limit set"

      {rows, sources} = queries(fn -> PeoplePage.rows(ctx.admin, %{kind: "all"}, 0, 10) end)
      refute "mishka_automation_usage_days" in sources
      refute "mishka_automation_budgets" in sources
      shown = Enum.find(rows, &(&1.id == spender.id))
      assert Decimal.equal?(shown.spent, "12.40") and Decimal.equal?(shown.cap, 40)
    end

    test "a master on All sites counts every site, on a picked site that site alone", ctx do
      %{admin: there} = live_workflow(%{"type" => "manual"}, site: ctx.other)
      usage!(ctx.other, person_id: there.id, cost: "3.25")

      view = open(ctx.master, @people)
      assert row_of(view, there) == "$3.25 · no limit set"

      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      rows = ctx.master |> open(@people) |> texts("[data-testid=people-row]")
      refute Enum.any?(rows, &(&1 =~ People.display(there.email)))
    end

    test "a site's admin counts only their site's spend of a master who spent on two", ctx do
      {:ok, _run} =
        MishkaAutomation.Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: ctx.workflow.id},
          ctx.master,
          ctx.site.id
        )

      usage!(ctx.site, person_id: ctx.master.id, cost: "1.50")
      usage!(ctx.other, person_id: ctx.master.id, cost: "8")

      rows = ctx.admin |> open(@people) |> texts("[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ "A master" and &1 =~ "$1.50"))
      refute Enum.any?(rows, &(&1 =~ "$9.50" or &1 =~ "$8.00"))
    end

    test "a reader who may not read usage sees a dash, never a number", ctx do
      usage!(ctx.site, person_id: ctx.admin.id, cost: "5")
      reader = create_user_with_permissions!([@project], site_id: ctx.site.id)

      view = open(reader, @people)
      assert row_of(view, ctx.admin) == "—"
    end
  end

  describe "one person" do
    test "Usage this month draws their spend, budget, tiles and 14 days", ctx do
      person = ctx.admin
      own = Ecto.UUID.generate()

      usage!(ctx.site, person_id: person.id, cost: "4")
      usage!(ctx.site, person_id: person.id, day: Date.add(ctx.today, -13), cost: "2")
      usage!(ctx.site, person_id: person.id, own_agent: true, step_run_id: own, cost: "1")
      usage!(ctx.site, person_id: person.id, own_agent: true, step_run_id: own, cost: "1")

      usage!(ctx.site,
        person_id: person.id,
        own_agent: true,
        step_run_id: Ecto.UUID.generate(),
        cost: "1"
      )

      budget!(ctx.site, scope: :person, scope_id: person.id, cap: 40)
      # The day 13 days ago is among the 14 bars, and in the sum only from the 14th of a month on.
      spent = if(ctx.today.day > 13, do: "$9.00", else: "$7.00")

      view = open(ctx.admin, @people <> "/" <> person.id)

      assert text(view, "[data-testid=person-usage]") =~ spent

      assert text(view, "[data-testid=person-usage-of]") == "of $40.00 this month"

      assert text(view, "[data-testid=person-usage-limit]") ==
               "When it is reached: their runs wait and the owner is asked."

      assert text(view, "[data-testid=person-stat-spend]") =~ spent
      assert text(view, "[data-testid=person-stat-spend]") =~ "of $40.00"

      tiles = texts(view, "[data-testid=person-usage-tile]")
      assert Enum.any?(tiles, &(&1 =~ ~r/^2\s*steps on their own agent$/))

      days = heights(view)
      assert length(days) == 14
      assert List.last(days) == 50
      assert hd(days) == 14
      assert Enum.slice(days, 1..12) |> Enum.all?(&(&1 == 2))

      assert text(view, "[data-testid=person-usage-first]") ==
               Localized.date(Date.add(ctx.today, -13), :MMMd)
    end

    test "a person with no usage and no budget says zero and no limit", ctx do
      view = open(ctx.admin, @people <> "/" <> ctx.admin.id)

      assert text(view, "[data-testid=person-usage-of]") == "this month, no limit set"
      assert text(view, "[data-testid=person-usage-limit]") =~ "No limit is set for them"
      assert text(view, "[data-testid=person-stat-spend]") =~ "$0.00"
      assert Enum.all?(heights(view), &(&1 == 2))
      refute has_element?(view, "[data-testid=person-usage] [data-testid=sample-chip]")
    end

    test "a call recorded while the page is open moves Usage this month", ctx do
      view = open(ctx.admin, @people <> "/" <> ctx.admin.id)
      follow_spend(ctx.site)

      usage!(ctx.site, person_id: ctx.admin.id, cost: "2.50")
      assert_spend(ctx.site)
      settled(view)

      assert text(view, "[data-testid=person-stat-spend]") =~ "$2.50"
    end

    test "a budget changed elsewhere moves their page and their row on People, amber from 75 percent",
         ctx do
      person = person!(ctx.site)

      MishkaAutomation.add_member!(
        %{project_id: ctx.workflow.project_id, user_id: person.id, role: :runner},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      usage!(ctx.site, person_id: person.id, cost: "30")
      budget = budget!(ctx.site, scope: :person, scope_id: person.id, cap: 41)

      people = open(ctx.admin, @people)
      page = open(ctx.admin, @people <> "/" <> person.id)
      assert row_of(people, person) == "$30.00 of $41"
      assert text(page, "[data-testid=person-usage-of]") == "of $41.00 this month"
      assert bars(people) == ["bg-[#5b57d6]"]
      assert bars(page) == ["bg-[#5b57d6]"]

      ref = watch_telemetry([LivePage.settled_event()])
      MishkaAutomation.change_budget!(budget, %{cap: 40}, actor: ctx.admin, tenant: ctx.site.id)

      for {view, module} <- [{people, PeopleIndex}, {page, PeopleShow}] do
        assert_receive {_event, ^ref, _measurements, %{page: ^module}}
        render_async(view)
      end

      assert row_of(people, person) == "$30.00 of $40"
      assert text(page, "[data-testid=person-usage-of]") == "of $40.00 this month"
      assert bars(people) == ["bg-[#e0a23a]"]
      assert bars(page) == ["bg-[#e0a23a]"]
    end

    test "a reader who may not read usage sees no Usage this month", ctx do
      reader = create_user_with_permissions!([@project], site_id: ctx.site.id)
      view = open(reader, @people <> "/" <> ctx.admin.id)

      refute has_element?(view, "[data-testid=person-usage]")
      assert text(view, "[data-testid=person-stat-spend]") =~ "—"
    end

    test "a person of another site is not here", ctx do
      %{admin: there} = live_workflow(%{"type" => "manual"}, site: ctx.other)
      usage!(ctx.other, person_id: there.id, cost: "7")

      view = open(ctx.admin, @people <> "/" <> there.id)
      assert has_element?(view, "[data-testid=person-not-found]")
      refute render(view) =~ "$7.00"
    end
  end

  describe "the Overview" do
    test "the band and Fuel are the month's day lines against the site budget", ctx do
      month!(ctx.site, days: ctx.today.day, cost: "2")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "1.20")
      usage!(ctx.site, kind: :knowledge, job: "knowledge.embed", cost: "0.30")
      usage!(ctx.site, kind: :eval, cost: "0.10")
      usage!(ctx.site, day: Date.add(month_start(ctx), -1), cost: "300")
      usage!(ctx.other, cost: "77")
      budget!(ctx.site, cap: 600)

      spent = Decimal.add(Decimal.new(ctx.today.day * 2), Decimal.new("1.60"))
      view = open(ctx.admin, @overview)

      assert text(view, "[data-testid=overview-band-spend] [data-role=value]") ==
               SpendPage.dollars(spent)

      assert text(view, "[data-testid=overview-band-spend] [data-role=note]") ==
               "of $600 · stops at the limit"

      refute has_element?(view, "[data-testid=overview-band-sample]")
      refute has_element?(view, "[data-testid=overview-fuel-sample]")
      assert text(view, "[data-testid=overview-fuel-spent]") == SpendPage.money(spent)
      assert text(view, "[data-testid=overview-fuel-cap]") == "of $600.00"

      assert text(view, "[data-testid=overview-fuel-projected]") ==
               "projected " <> SpendPage.money(Spend.projection(spent, ctx.today), 0)

      assert text(view, "[data-testid=overview-fuel-model]") ==
               "Models " <> SpendPage.money(Decimal.new(ctx.today.day * 2))

      assert text(view, "[data-testid=overview-fuel-knowledge]") == "Knowledge $0.30"
      assert text(view, "[data-testid=overview-fuel-eval]") == "Evals $0.10"
      assert text(view, "[data-testid=overview-fuel-tool]") == "Tools $1.20"
      assert text(view, "[data-testid=overview-fuel-agent]") == "Coding agents No calls yet"
    end

    test "a site with no spend and no budget says zero and no limit", ctx do
      view = open(ctx.admin, @overview)

      assert text(view, "[data-testid=overview-band-spend] [data-role=value]") == "$0"
      assert text(view, "[data-testid=overview-band-spend] [data-role=note]") == "no limit set"
      assert text(view, "[data-testid=overview-fuel-cap]") == "no limit set"

      for kind <- ~w(model tool agent),
          do: assert(text(view, "[data-testid=overview-fuel-#{kind}]") =~ "No calls yet")

      refute has_element?(view, "[data-testid=overview-fuel-knowledge]")
      refute has_element?(view, "[data-testid=overview-fuel-eval]")
    end

    test "a master on All sites counts every site, on a picked site that site alone", ctx do
      usage!(ctx.site, cost: "3")
      usage!(ctx.other, cost: "4")

      all = SpendPage.month(nil, ctx.master)
      view = open(ctx.master, @overview)

      assert text(view, "[data-testid=overview-fuel-spent]") == SpendPage.money(all.spent)
      assert Decimal.compare(all.spent, 7) != :lt

      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      view = open(ctx.master, @overview)
      assert text(view, "[data-testid=overview-fuel-spent]") == "$3.00"
    end

    test "a reader who may not read usage sees no Fuel and no spend in the band", ctx do
      usage!(ctx.site, cost: "3")
      reader = create_user_with_permissions!([@project], site_id: ctx.site.id)
      view = open(reader, @overview)

      assert has_element?(view, "[data-testid=page-head]")
      refute has_element?(view, "[data-testid=overview-band-spend]")
      refute has_element?(view, "[data-testid=overview-fuel]")
    end

    test "a call recorded while the page is open moves the month", ctx do
      view = open(ctx.admin, @overview)
      ref = watch_telemetry([Index.read_event()])

      usage!(ctx.site, cost: "5.10")
      assert_receive {_event, ^ref, %{spent: 5.1}, _metadata}

      assert text(view, "[data-testid=overview-fuel-spent]") == "$5.10"
    end
  end

  describe "the Control room" do
    test "model calls, the spend, the Budgets box and the Models chip are the site's", ctx do
      usage!(ctx.site, tokens_in: 900, tokens_out: 100, cost: "0.40")
      usage!(ctx.site, tokens_in: 90, tokens_out: 10, cost: "0.10")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "0.50")
      usage!(ctx.other, tokens_in: 5_000, cost: "9")
      budget!(ctx.site, cap: 100)

      run = start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)

      Ash.Seed.seed!(RunEvent, %{
        site_id: ctx.site.id,
        run_id: run.id,
        kind: "model_call",
        message: "claude-sonnet-4-5 · 1,000 tokens · $0.40"
      })

      view = open(ctx.admin, @control)

      assert text(view, "[data-testid=control-vital-models] [data-role=value]") == "2"
      assert text(view, "[data-testid=control-vital-models] [data-role=note]") =~ "1,100 tokens"
      assert text(view, "[data-testid=control-vital-spend] [data-role=value]") == "$1"

      assert text(view, "[data-testid=control-vital-spend] [data-role=note]") ==
               "of $100 · stops at the limit"

      refute has_element?(view, "[data-testid=control-vital-sample]")

      budget = text(view, "[data-testid=control-node][data-id=budget]")
      assert budget =~ "1%" and budget =~ "$1.00 of $100"

      assert text(view, "[data-testid=control-source-model] [data-role=count]") == "1"
    end

    test "a master on All sites counts every site's model calls", ctx do
      usage!(ctx.site, tokens_in: 10)
      usage!(ctx.other, tokens_in: 10)

      read = ControlPage.read(ctx.master)
      assert read.model_calls.count >= 2

      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      master = %{ctx.master | site_id: ctx.site.id}
      assert ControlPage.read(master).model_calls.count == 1
    end
  end
end
