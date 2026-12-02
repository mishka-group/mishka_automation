# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.ClockTest do
  @moduledoc """
  A schedule's cron line is read in its own time zone, any IANA zone the server knows, and the
  trigger forms offer those zones, UTC first.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Triggers.Clock
  alias MishkaAutomationWeb.Templates.WorkflowParts

  test "a cron line fires at its hour in its own zone, answered in UTC" do
    from = ~U[2026-12-02 06:00:00Z]

    assert Clock.next("0 9 * * *", "Etc/UTC", from) == ~U[2026-12-02 09:00:00Z]
    assert Clock.next("0 9 * * *", "Europe/Berlin", from) == ~U[2026-12-02 08:00:00Z]
    assert Clock.next("0 9 * * *", "Asia/Tehran", from) == ~U[2026-12-03 05:30:00Z]
    assert Clock.next("0 9 * * *", "America/New_York", from) == ~U[2026-12-02 14:00:00Z]
  end

  test "a summer date moves with the zone's own clock change" do
    assert Clock.next("0 9 * * *", "Europe/Berlin", ~U[2026-07-01 00:00:00Z]) ==
             ~U[2026-07-01 07:00:00Z]
  end

  test "the forms offer every zone the server knows, UTC first" do
    [first | rest] = WorkflowParts.timezone_options()

    assert first == "Etc/UTC"
    assert "Europe/Berlin" in rest and "Asia/Tehran" in rest and "America/New_York" in rest
    assert length(rest) > 300
    assert rest == Enum.sort(rest)
    assert Enum.all?(rest, &match?({:ok, _now}, DateTime.now(&1)))
  end
end
