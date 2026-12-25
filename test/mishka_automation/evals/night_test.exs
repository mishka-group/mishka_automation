# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.NightTest do
  # The core's memory of the settings reads from its own process.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Evals.Night

  doctest Night

  setup :automation_site

  test "a site has a night at two until it says otherwise, in its own time zone", ctx do
    assert Night.of(ctx.site.id) == %{
             on?: true,
             hour: 2,
             cap: Decimal.new(3),
             tell: :owner,
             on_tool?: true,
             on_plugin?: true
           }

    {:ok, _kept} = Night.put(ctx.admin, ctx.site.id, %{on?: true, hour: 4})

    assert Night.of(ctx.site.id) == %{
             on?: true,
             hour: 4,
             cap: Decimal.new(3),
             tell: :owner,
             on_tool?: true,
             on_plugin?: true
           }

    {:ok, local} = DateTime.shift_zone(~U[2026-12-23 12:00:00Z], Night.zone(ctx.site.id))
    at_four = DateTime.add(~U[2026-12-23 12:00:00Z], 4 - local.hour, :hour)
    assert Night.due?(ctx.site.id, at_four)
    refute Night.due?(ctx.site.id, DateTime.add(at_four, 1, :hour))

    {:ok, _kept} = Night.put(ctx.admin, ctx.site.id, %{on?: false, hour: 4})
    refute Night.due?(ctx.site.id, at_four)
  end

  test "it takes the settings area to change it", ctx do
    person =
      create_user_with_permissions!(["admin:dashboard:automation:evals:write"],
        site_id: ctx.site.id
      )

    assert {:error, _forbidden} = Night.put(person, ctx.site.id, %{on?: false, hour: 2})
  end
end
