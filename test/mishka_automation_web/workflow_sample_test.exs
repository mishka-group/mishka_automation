# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowSampleTest do
  @moduledoc """
  The placeholders the pages show until Automation records them
  (`MishkaAutomationWeb.Workflow.Sample`): a sample step's stand-in kind, a draft's list and
  its versions' evals.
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

  test "a draft with an AI step ends its list with its checks, as a sample" do
    own = [%{key: "sandbox", label: "Try it once in the sandbox", done: false, action: "try"}]

    assert Sample.draft_items([%{kind: :auto}], own) == own

    assert [%{key: "sandbox"}, %{key: "checks", sample?: true}] =
             Sample.draft_items([%{kind: :ai}], own)
  end

  test "a version's evals are a sample for a workflow with an AI step, and none without" do
    workflow = %{id: "01a251d8-903e-753b-993e-d83805ff477a"}
    assert unmarked(Sample.version_evals(workflow, [%{kind: :ai}], 0)) =~ ~r/^(\d+) of \1 passed$/
    assert unmarked(Sample.version_evals(workflow, [%{kind: :auto}], 0)) == "no AI part"
  end
end
