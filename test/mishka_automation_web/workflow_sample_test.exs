# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowSampleTest do
  @moduledoc """
  The placeholders the pages show until Automation records them
  (`MishkaAutomationWeb.Workflow.Sample`): a sample step's stand-in kind and what a run cost.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomationWeb.Workflow.Sample

  test "a condition or HTTP step whose id starts with a kind shows that kind; others keep their type's" do
    assert Sample.kind(%{"type" => "condition", "id" => "ai_write"}) == :ai
    assert Sample.kind(%{"type" => "http", "id" => "check_code"}) == :check
    assert Sample.kind(%{"type" => "condition", "id" => "agent_fix"}) == :agent
    assert Sample.kind(%{"type" => "http", "id" => "fetch"}) == :tool

    assert Sample.kind(%{"type" => "condition", "id" => "plan"}) ==
             Sample.kind(%{"type" => "condition"})

    assert Sample.kind(%{"type" => "delay", "id" => "ai_wait"}) != :ai
  end

  test "a run's budget counts only the steps that ran, against the run's cap" do
    lane = [
      %{kind: :ai, state: :done, attempts: [%{}]},
      %{kind: :agent, state: :kept, attempts: []},
      %{kind: :check, state: :fail, attempts: [%{}, %{}]},
      %{kind: :ai, state: :todo, attempts: []}
    ]

    assert Sample.run_budget(lane) == %{spent: "$0.050", cap: "$0.50", pct: 10}

    tiles = Map.new(Sample.step_costs(Enum.at(lane, 2)), &{&1.key, &1})
    assert tiles["tries"].value == "2"
    assert tiles["tries"].note == "2 tries"
    assert tiles["cost"].value == "$0.010"
    assert tiles["model"].value == "0"
  end

  test "a draft with an AI step lists a budget and its eval cases first, and never only its own items" do
    workflow = %{id: "01a251d8-903e-753b-993e-d83805ff477a", shown_state: :draft}
    own = [%{key: "sandbox", label: "Try it once in the sandbox", done: false, action: "try"}]

    assert Sample.draft_items(workflow, [%{kind: :auto}], own) == own

    keys = workflow |> Sample.draft_items([%{kind: :ai}], own) |> Enum.map(& &1.key)
    assert keys == ["budget", "evals", "sandbox", "checks"]
  end

  test "the newest version's evals say what the suite's last run says" do
    workflow = %{id: "01a251d8-903e-753b-993e-d83805ff477a", shown_state: :failing}
    lane = [%{kind: :ai}]
    %{passed: passed, total: total} = Sample.suite(workflow, lane)

    assert passed < total
    assert unmarked(Sample.version_evals(workflow, lane, 0)) == "#{passed} of #{total} passed"
    assert unmarked(Sample.version_evals(workflow, lane, 1)) == "#{total} of #{total} passed"
    assert unmarked(Sample.version_evals(workflow, [%{kind: :auto}], 0)) == "no AI part"
  end

  test "a workflow's cost a run is priced from its live version's steps, n/a before a run" do
    steps = [
      %{"id" => "ai_write", "type" => "http"},
      %{"id" => "check_it", "type" => "condition"},
      %{"id" => "wait", "type" => "delay"}
    ]

    workflow = %{well_share: 1.0, live_version: %{definition: %{"steps" => steps}}}

    assert MishkaAutomationWeb.Templates.WorkflowParts.cost(workflow) == "$0.05"
    assert MishkaAutomationWeb.Templates.WorkflowParts.cost(%{well_share: nil}) == "n/a"
  end
end
