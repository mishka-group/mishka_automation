# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowSampleTest do
  @moduledoc """
  The placeholders the pages show until Automation records them
  (`MishkaAutomationWeb.Workflow.Sample`): a sample step's stand-in kind.
  """
  use ExUnit.Case, async: true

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
end
