# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.SiteZoneTest do
  @moduledoc """
  A schedule on "Same as the site" (#367) runs at its hour on the clock of its site, two sites at two
  moments, and moves once the site names another zone; one that names its own zone stays.
  """
  # The settings' cache and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{SiteClock, Trigger}
  alias MishkaAutomation.Triggers.{Clock, Defaults}
  alias MishkaCmsCore.Settings

  @cron "0 9 * * *"

  setup do
    one = live_workflow(%{"type" => "schedule", "settings" => %{"cron" => @cron}})
    two = live_workflow(%{"type" => "schedule", "settings" => %{"cron" => @cron}})
    drain()
    %{one: one, two: two}
  end

  defp own!(part, settings) do
    attrs = %{
      workflow_id: part.workflow.id,
      type: "schedule",
      settings: Map.put(settings, "cron", @cron)
    }

    MishkaAutomation.add_trigger!(attrs, opts(part))
  end

  defp followed(part) do
    [row] =
      part.workflow.id
      |> MishkaAutomation.list_triggers!(opts(part))
      |> Enum.filter(& &1.from_draft)

    row.next_at
  end

  defp next(row), do: Ash.get!(Trigger, row.id, authorize?: false, tenant: row.site_id).next_at

  defp nine?(at, zone) do
    local = DateTime.shift_zone!(at, zone)
    {local.hour, local.minute} == {9, 0}
  end

  test "moves with its site, not with another, and stays where it names its own", ctx do
    own = own!(ctx.one, %{"timezone" => "Asia/Dubai"})
    site = own!(ctx.one, %{"timezone" => "site"})
    assert nine?(next(own), "Asia/Dubai")

    site_zone!(ctx.one, "Asia/Tokyo")
    site_zone!(ctx.two, "America/Los_Angeles")
    drain()

    assert nine?(followed(ctx.one), "Asia/Tokyo")
    assert nine?(next(site), "Asia/Tokyo")
    assert nine?(followed(ctx.two), "America/Los_Angeles")
    assert nine?(next(own), "Asia/Dubai")

    site_zone!(ctx.one, "Europe/Berlin")
    drain()

    assert nine?(followed(ctx.one), "Europe/Berlin")
    assert nine?(followed(ctx.two), "America/Los_Angeles")
  end

  test "goes back with the site to the zone for all sites", ctx do
    site_zone!(ctx.one, "Asia/Tokyo")
    drain()
    assert nine?(followed(ctx.one), "Asia/Tokyo")

    master = create_user_with_permissions!(["*"])
    {:ok, _gone} = Settings.delete_as(master, SiteClock.setting(), ctx.one.site.id)
    drain()

    assert nine?(followed(ctx.one), SiteClock.zone(nil))
  end

  test "a start that has come is left to its own job", ctx do
    row = own!(ctx.one, %{"timezone" => "site"})
    due = DateTime.add(DateTime.utc_now(), -30)
    Ash.Seed.update!(row, %{next_at: due})

    Trigger
    |> Ash.ActionInput.for_action(:follow_zone, %{site_id: ctx.one.site.id},
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.run_action!()

    assert DateTime.compare(next(row), due) == :eq
  end

  test "is worked out over both changes of the clock" do
    # Nine in the morning is 08:00 in winter and 07:00 in summer, by UTC.
    assert Clock.next(@cron, "Europe/Berlin", ~U[2026-03-28 08:00:00Z]) ==
             ~U[2026-03-29 07:00:00Z]

    assert Clock.next(@cron, "Europe/Berlin", ~U[2026-10-24 07:00:00Z]) ==
             ~U[2026-10-25 08:00:00Z]
  end

  test "\"Defaults for triggers\" starts a schedule on the site's zone, or on the one it names",
       ctx do
    if SiteClock.of_core?(), do: assert(Defaults.get("timezone", ctx.one.site.id) == "site")

    for zone <- ["site", "Asia/Dubai"] do
      {:ok, _values} = Defaults.save(ctx.one.admin, ctx.one.site.id, %{"timezone" => zone})
      assert Defaults.get("timezone", ctx.one.site.id) == zone
    end

    assert {:error, _refused} =
             Defaults.save(ctx.one.admin, ctx.one.site.id, %{"timezone" => "Mars/Base"})
  end
end
