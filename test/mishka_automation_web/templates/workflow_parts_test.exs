# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowPartsTest do
  @moduledoc "The words the workflow pages share: a share of the runs."
  use ExUnit.Case, async: true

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

  test "a number is grouped, and none is 0" do
    assert Overview.Parts.number(14_194) == "14,194"
    assert Overview.Parts.number(nil) == "0"
  end
end
