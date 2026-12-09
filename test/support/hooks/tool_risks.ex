# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ToolRisks do
  @moduledoc """
  A test extension naming the risk class of its tools on `"automation:tool_risks"`: its publish
  is a payment, and one update names a class no plugin brings.
  """

  def call(%{risks: risks} = data) do
    named =
      risks
      |> Map.put("automation_test:project:publish", "payments")
      |> Map.put("automation_test:project:update_1", "no_such_class")

    {:reply, %{data | risks: named}}
  end
end
