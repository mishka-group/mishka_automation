# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SiteClockTest do
  @moduledoc """
  The clock of a site (#367): two sites with two zones have two days at one moment, a day the clock
  changes on is as long as it is, and what a page, a count and a budget call today is that day.
  """
  # The settings' cache is every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.{SiteClock, Spend, Workflow}
  alias MishkaAutomation.Spend.Budgets
  alias MishkaAutomation.Workflow.Trust

  doctest SiteClock

  # Midday of the 27th in Tokyo, the evening of the 26th in Los Angeles.
  @now ~U[2026-12-27 03:00:00.000000Z]

  setup do
    tokyo = live_workflow()
    angeles = live_workflow()
    site_zone!(tokyo, "Asia/Tokyo")
    site_zone!(angeles, "America/Los_Angeles")
    %{tokyo: tokyo, angeles: angeles}
  end

  describe "two sites with two zones" do
    test "have two days, two midnights and two months at one moment", ctx do
      %{tokyo: %{site: tokyo}, angeles: %{site: angeles}} = ctx

      assert SiteClock.today(tokyo.id, @now) == ~D[2026-12-27]
      assert SiteClock.today(angeles.id, @now) == ~D[2026-12-26]

      assert SiteClock.day_start(tokyo.id, @now) == ~U[2026-12-26 15:00:00.000000Z]
      assert SiteClock.day_start(angeles.id, @now) == ~U[2026-12-26 08:00:00.000000Z]
      assert SiteClock.day_start(angeles.id, @now, 1) == ~U[2026-12-27 08:00:00.000000Z]

      assert SiteClock.month_start(tokyo.id, @now) == ~U[2026-11-30 15:00:00.000000Z]
      assert SiteClock.month_start(angeles.id, @now) == ~U[2026-12-01 08:00:00.000000Z]
    end

    test "tell one moment on two clocks, a record's by its site", ctx do
      %{tokyo: %{site: tokyo, workflow: workflow}, angeles: %{site: angeles}} = ctx

      assert SiteClock.text(@now, "%-d %b %H:%M", tokyo.id) == "27 Dec 12:00"
      assert SiteClock.text(@now, "%-d %b %H:%M", workflow) == "27 Dec 12:00"
      assert SiteClock.text(DateTime.to_naive(@now), "%H:%M", angeles.id) == "19:00"

      assert @now |> SiteClock.full(angeles.id) |> unmarked() ==
               "26 Dec 2026, 19:00 (America/Los_Angeles)"
    end

    test "offer the site's own zone first, and a schedule names it or another", ctx do
      %{tokyo: %{site: tokyo}, angeles: %{site: angeles}} = ctx

      assert [{same, "site"} | _zones] = SiteClock.options(tokyo.id)
      assert unmarked(same) == "Same as the site (Asia/Tokyo)"

      for settings <- [%{}, %{"timezone" => ""}, %{"timezone" => "site"}] do
        assert SiteClock.follows?(settings)
        assert SiteClock.schedule_zone(settings, tokyo.id) == "Asia/Tokyo"
        assert SiteClock.settled(settings, angeles.id)["timezone"] == "America/Los_Angeles"
      end

      own = %{"timezone" => "Asia/Dubai"}
      refute SiteClock.follows?(own)
      assert SiteClock.schedule_zone(own, tokyo.id) == "Asia/Dubai"
    end
  end

  describe "a day the clock changes on" do
    test "has 23 or 25 hours, and one that begins nowhere or twice has one beginning" do
      hours = fn date, zone ->
        DateTime.diff(
          SiteClock.starts_at(Date.add(date, 1), zone),
          SiteClock.starts_at(date, zone),
          :hour
        )
      end

      assert hours.(~D[2026-03-29], "Europe/Berlin") == 23
      assert hours.(~D[2026-10-25], "Europe/Berlin") == 25

      # Beirut's clock goes from midnight to one, Havana's from one back to midnight.
      assert hours.(~D[2026-03-29], "Asia/Beirut") == 23

      assert SiteClock.starts_at(~D[2026-11-01], "America/Havana") ==
               ~U[2026-11-01 04:00:00.000000Z]

      assert hours.(~D[2026-11-01], "America/Havana") == 25
    end
  end

  describe "today's counts" do
    setup ctx do
      Enum.each([ctx.tokyo, ctx.angeles], fn part ->
        start = SiteClock.day_start(part.site.id)

        for at <- [start, DateTime.add(start, -1, :second)],
            do: ran!(part, at)
      end)
    end

    defp ran!(part, at) do
      %{workflow_id: part.workflow.id}
      |> start_run!(opts(part))
      |> Ash.Seed.update!(%{state: :succeeded, inserted_at: at})
    end

    defp read!(part, load),
      do: Ash.get!(Workflow, part.workflow.id, [{:load, load} | opts(part)])

    test "begin at each site's midnight", ctx do
      for part <- [ctx.tokyo, ctx.angeles] do
        assert read!(part, [:runs_today]).runs_today == 1
      end
    end

    test "are drawn on each site's days, the last today", ctx do
      for part <- [ctx.tokyo, ctx.angeles] do
        days = read!(part, [:runs_by_day]).runs_by_day
        today = SiteClock.today(part.site.id)

        assert length(days) == 14
        assert %{"day" => day, "runs" => 1, "failed" => 0} = List.last(days)
        assert day == Date.to_iso8601(today)
        assert %{"runs" => 1} = Enum.at(days, -2)
        assert days |> hd() |> Map.fetch!("day") == today |> Date.add(-13) |> Date.to_iso8601()
      end
    end

    test "and the days a level is earned over are the site's", ctx do
      %{site: site, admin: admin} = ctx.tokyo

      %{workflow: workflow} =
        part = live_workflow(%{"type" => "manual"}, site: site, admin: admin)

      # 23:00 and 01:00 in Tokyo, one day of UTC, after its level began.
      later = SiteClock.day_start(site.id, DateTime.utc_now(), 2)
      for hour <- [-1, 1], do: ran!(part, DateTime.add(later, hour, :hour))

      evidence = Ash.load!(workflow, [:evidence], opts(part)).evidence
      assert Trust.numbers(evidence).days == 2
    end
  end

  describe "a daily budget" do
    test "counts each site's own day, and ends at its midnight", ctx do
      %{tokyo: %{site: tokyo}, angeles: %{site: angeles}} = ctx

      for site <- [tokyo, angeles] do
        usage!(site, cost: "2", day: Spend.today(site.id, @now))
      end

      assert_spent(tokyo, :site, {:day, ~D[2026-12-27]}, 2)
      assert_spent(tokyo, :site, {:day, ~D[2026-12-26]}, 0)
      assert_spent(angeles, :site, {:day, ~D[2026-12-26]}, 2)

      assert Spend.ends_at(tokyo.id, {:day, ~D[2026-12-27]}) == ~U[2026-12-27 15:00:00.000000Z]
      assert Spend.ends_at(angeles.id, {:day, ~D[2026-12-26]}) == ~U[2026-12-27 08:00:00.000000Z]
    end

    test "ends at the first of two midnights", ctx do
      site_zone!(ctx.tokyo, "America/Havana")

      assert Spend.ends_at(ctx.tokyo.site.id, {:day, ~D[2026-10-31]}) ==
               ~U[2026-11-01 04:00:00.000000Z]
    end

    test "is told on a day without a midnight", ctx do
      %{site: site, admin: admin} = ctx.tokyo
      site_zone!(ctx.tokyo, "Asia/Beirut")
      spent!(site, ~U[2026-03-28 22:10:00.000000Z], "3")

      # 12:00 in Beirut, eleven hours after its day began at one.
      today = Budgets.today(site.id, admin, ~U[2026-03-29 09:00:00Z])

      assert today.day == ~D[2026-03-29]
      assert Decimal.equal?(today.spent, 3)
      assert [nothing, first | _hours] = today.hours
      assert Decimal.equal?(nothing, 0) and Decimal.equal?(first, 3)
      assert today.hours_left == 12
    end

    test "counts the 25th hour of a long day, and the hour read twice as one", ctx do
      %{site: site, admin: admin} = ctx.tokyo
      site_zone!(ctx.tokyo, "Europe/Berlin")

      # 02:30 in summer time, 02:30 again an hour later, and 23:30.
      spent!(site, ~U[2026-10-25 00:30:00.000000Z], "1")
      spent!(site, ~U[2026-10-25 01:30:00.000000Z], "2")
      spent!(site, ~U[2026-10-25 22:30:00.000000Z], "4")

      today = Budgets.today(site.id, admin, ~U[2026-10-25 22:45:00Z])

      assert Decimal.equal?(today.spent, 7)
      assert length(today.hours) == 24
      assert Decimal.equal?(Enum.at(today.hours, 2), 3)
      assert Decimal.equal?(List.last(today.hours), 4)
      assert today.hours_left == 1
    end

    defp spent!(site, at, cost) do
      site
      |> usage!(cost: cost, day: Spend.today(site.id, at))
      |> Ash.Seed.update!(%{inserted_at: at})
    end
  end

  # The older core has no clock for a page: every time on one is UTC there.
  if SiteClock.of_core?() do
    describe "a page" do
      test "tells its times on the clock of the site its admin works in", ctx do
        zones = MishkaCmsCore.Runtime.TimeZones

        for {part, said} <- [{ctx.tokyo, "27 Dec 12:00"}, {ctx.angeles, "26 Dec 19:00"}] do
          zones.using(part.site.id, fn ->
            assert SiteClock.page_zone() == SiteClock.zone(part.site.id)
            assert SiteClock.text(@now, "%-d %b %H:%M") == said
            assert SiteClock.page_today(@now) == SiteClock.today(part.site.id, @now)
          end)
        end
      end
    end
  end
end
