# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowPartsTest do
  @moduledoc "What the workflow pages share: the words of a share and of how long ago, and what fits a view."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomationWeb.Overview
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.Page

  test "a share is written to one digit, a half rounded up, and a whole one without it" do
    assert WorkflowParts.percent(0.989) == "98.9%"
    assert WorkflowParts.percent(1.0) == "100%"
    assert WorkflowParts.percent(23 / 80) == "28.8%"
    assert WorkflowParts.well(%{well_share: 0.95}) == "95%"
    assert Overview.Parts.share(nil) == "n/a"
  end

  test "the share of the last runs has no digit after the comma, as many of twenty as it always had" do
    for finished <- 1..20, well <- 0..finished do
      assert Page.share(%{"finished" => finished, "well" => well}) ==
               "#{round(well / finished * 100)}%"
    end
  end

  test "how long ago reads just now, then whole minutes, hours, days and the day" do
    now = ~U[2026-11-20 12:00:20Z]
    ago = &(now |> DateTime.add(-&1) |> WorkflowParts.ago(now) |> unmark())

    assert ago.(0) == "just now"
    assert ago.(59) == "just now"
    assert ago.(110) == "1 min. ago"
    assert ago.(720) == "12 min. ago"
    assert ago.(61 * 60) == "1 hr. ago"
    assert ago.(24 * 3600 - 1) == "23 hr. ago"
    assert ago.(25 * 3600) == "yesterday"
    assert ago.(2 * 86_400) == "2 days ago"
    assert ago.(11 * 86_400) == "on Nov 9"
    assert unmark(WorkflowParts.ago(nil, now)) == "just now"
  end

  test "a day long ago is said on the clock of the page's site" do
    late = ~U[2026-11-08 23:30:00Z]
    now = ~U[2026-11-20 12:00:00Z]

    assert late |> WorkflowParts.ago(now) |> unmark() == "on Nov 8"

    late
    |> DateTime.shift_zone!("Europe/Berlin")
    |> then(&assert(&1 |> WorkflowParts.ago(now) |> unmark() == "on Nov 9"))
  end

  test "no bulk action that starts, pauses or turns on fits the archived view" do
    for kind <- [:run_now, :pause, :resume], {view, fits?} <- [active: true, archived: false] do
      state = %{archive_status: view, filter_values: %{}}
      assert {kind, view, WorkflowParts.fits_view?(kind, state)} == {kind, view, fits?}
    end
  end

  test "a number is grouped, and none is 0" do
    assert Overview.Parts.number(14_194) == "14,194"
    assert Overview.Parts.number(nil) == "0"
  end
end
