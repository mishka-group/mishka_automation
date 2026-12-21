# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.PageTest do
  @moduledoc """
  What the pages draw of spend (#268): a month, its parts and its budget, a person's days, the
  calls of the last two minutes and one run's spend, each one aggregate query, read from the day
  lines (never the usage rows) except where a day line cannot say it; one site never counts
  another's, and a master on All sites counts every site.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.Spend
  alias MishkaAutomation.Spend.Page

  doctest MishkaAutomation.Spend.Page

  setup :automation_site

  setup ctx do
    other = create_site!(name: "shop")
    master = create_user_with_permissions!(["admin:dashboard:*"])
    %{other: other, master: master, today: Spend.today(ctx.site.id)}
  end

  defp equal?(value, expected), do: Decimal.equal?(value, Decimal.new("#{expected}"))

  describe "month/3" do
    test "sums the month by kind, against the site's budget, in two queries", ctx do
      month!(ctx.site, days: ctx.today.day, cost: "2.00")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "1.50")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "0.50")
      usage!(ctx.site, day: Date.add(Date.beginning_of_month(ctx.today), -1), cost: "40")
      usage!(ctx.other, cost: "99")
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 20)

      {month, sources} = queries(fn -> Page.month(ctx.site.id, ctx.admin) end)

      spent = ctx.today.day * 2 + 2
      assert equal?(month.spent, spent)
      assert equal?(month.cap, 600)
      assert month.pct == Page.pct(Decimal.new(spent), Decimal.new(600))
      assert month.start == Date.beginning_of_month(ctx.today)
      assert month.today == ctx.today
      assert month.projected == Spend.projection(Decimal.new(spent), ctx.today)

      parts = Map.new(month.parts, &{&1.kind, &1})
      assert equal?(parts.model.cost, ctx.today.day * 2) and parts.model.calls == ctx.today.day
      assert equal?(parts.tool.cost, 2) and parts.tool.calls == 2
      assert equal?(parts.agent.cost, 0) and parts.agent.calls == 0

      assert sources == ["mishka_automation_usage_days", "mishka_automation_budgets"]
    end

    test "a site with no spend and no budget says zero and no cap", ctx do
      month = Page.month(ctx.site.id, ctx.admin)

      assert equal?(month.spent, 0)
      assert month.cap == nil
      assert month.pct == 0.0
      assert Enum.all?(month.parts, &(&1.calls == 0))
    end

    test "a master on All sites counts every site's month and budgets", ctx do
      usage!(ctx.site, cost: "3")
      usage!(ctx.other, cost: "4")
      budget!(ctx.site, cap: 100)
      budget!(ctx.other, cap: 50)

      month = Page.month(nil, ctx.master)

      assert Decimal.compare(month.spent, 7) != :lt
      assert Decimal.compare(month.cap, 150) != :lt
    end
  end

  describe "days/4" do
    test "names each of the person's last 14 days, the oldest first, in one query", ctx do
      person = ctx.admin.id
      usage!(ctx.site, person_id: person, cost: "1.25")
      usage!(ctx.site, person_id: person, day: Date.add(ctx.today, -13), cost: "2")
      usage!(ctx.site, person_id: person, day: Date.add(ctx.today, -14), cost: "9")
      usage!(ctx.site, person_id: Ecto.UUID.generate(), cost: "5")
      usage!(ctx.other, person_id: person, cost: "7")

      {days, sources} = queries(fn -> Page.days(ctx.site.id, person, ctx.admin) end)

      assert days.first == Date.add(ctx.today, -13)
      assert length(days.costs) == 14
      assert equal?(hd(days.costs), 2)
      assert equal?(List.last(days.costs), "1.25")
      assert days.costs |> Enum.slice(1..12) |> Enum.all?(&equal?(&1, 0))
      assert sources == ["mishka_automation_usage_days"]
    end
  end

  describe "live/3" do
    test "counts the model calls of the last minute, their tokens and the spend of each span",
         ctx do
      usage!(ctx.site, tokens_in: 100, tokens_out: 20, cache_read: 5, cost: "0.10")
      usage!(ctx.site, tokens_in: 10, tokens_out: 2, cost: "0.20")
      usage!(ctx.site, kind: :tool, tool: "web.fetch", cost: "0.30")
      usage!(ctx.other, tokens_in: 999)

      {live, sources} = queries(fn -> Page.live(ctx.site.id, ctx.admin) end)

      assert live.count == 2
      assert live.tokens == 137
      assert Enum.sum(live.spans) == 2 and length(live.spans) == 12
      assert equal?(Enum.reduce(live.spend, &Decimal.add/2), "0.60")
      assert equal?(List.last(live.spend), "0.60")
      assert sources == ["mishka_automation_usages"]
    end

    test "is nothing before the last two minutes", ctx do
      usage!(ctx.site, cost: "1")
      live = Page.live(ctx.site.id, ctx.admin, DateTime.add(DateTime.utc_now(), 3, :minute))

      assert live.count == 0 and Enum.sum(live.spans) == 0
      assert Enum.all?(live.spend, &equal?(&1, 0))
    end
  end

  describe "run/3" do
    test "sums one run's calls, tokens and cost in one query", ctx do
      run_id = Ecto.UUID.generate()
      usage!(ctx.site, run_id: run_id, tokens_in: 1_000, tokens_out: 640, cost: "0.0042")
      usage!(ctx.site, run_id: run_id, kind: :tool, tool: "web.fetch", cost: "0.001")
      usage!(ctx.site, run_id: Ecto.UUID.generate(), cost: "5")

      {run, sources} = queries(fn -> Page.run(ctx.site.id, run_id, ctx.admin) end)

      assert run.calls == 2 and run.tokens == 1_640
      assert equal?(run.cost, "0.0052")
      assert sources == ["mishka_automation_usages"]
    end

    test "of another site is nothing", ctx do
      run_id = Ecto.UUID.generate()
      usage!(ctx.other, run_id: run_id, cost: "5")

      assert %{calls: 0, tokens: 0} = Page.run(ctx.site.id, run_id, ctx.admin)
    end
  end

  test "reads?/1 is a reader of usage alone", ctx do
    assert Page.reads?(ctx.admin)
    assert Page.reads?(ctx.master)
    refute Page.reads?(create_user_with_permissions!(["admin:dashboard:automation:settings"]))
    refute Page.reads?(nil)
  end
end
