# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowSampleTest do
  @moduledoc """
  The placeholders the pages show until Automation records them
  (`MishkaAutomationWeb.Workflow.Sample`): a sample step's stand-in kind, a draft's list,
  its versions' evals and what a template usually costs.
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

  test "a draft with an AI step lists its eval cases and its checks as samples around its own items" do
    workflow = %{id: "01a251d8-903e-753b-993e-d83805ff477a", shown_state: :draft}
    own = [%{key: "sandbox", label: "Try it once in the sandbox", done: false, action: "try"}]

    assert Sample.draft_items(workflow, [%{kind: :auto}], own) == own

    items = Sample.draft_items(workflow, [%{kind: :ai}], own)
    assert Enum.map(items, & &1.key) == ["evals", "sandbox", "checks"]
    assert for(%{sample?: true, key: key} <- items, do: key) == ["evals", "checks"]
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

  test "a template's usual cost is priced from the kinds of its steps" do
    assert unmarked(Sample.usual_cost([%{kind: :ai}, %{kind: :check}])) == "about $0.05 a run"
    assert unmarked(Sample.usual_cost([%{kind: :auto}])) == "nothing, it calls no model"
  end
end
