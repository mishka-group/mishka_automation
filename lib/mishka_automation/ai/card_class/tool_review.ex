# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CardClass.ToolReview do
  @moduledoc """
  The card class `tool_review` (#260): an agent step's model asks to use a tool a person approves
  first (`MishkaAutomation.AI.StepType.Agent.Review`). It claims no card by itself: the agent
  step names it in the decision it returns.
  """
  use MishkaAutomation.CardClass,
    key: "tool_review",
    label: "Tool review",
    summary: "An agent asks to use a tool as you.",
    tone: :indigo

  @impl true
  def claims?(_facts), do: false
end
