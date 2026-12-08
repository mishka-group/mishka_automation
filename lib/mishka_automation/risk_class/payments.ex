# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RiskClass.Payments do
  @moduledoc ~s(The core risk class `payments`. It claims no tool by itself: a step type or a plugin of `"automation:tool_risks"` names it.)
  use MishkaAutomation.RiskClass,
    key: "payments",
    label: "Payments",
    summary: "Charges, refunds and payout settings."

  @impl true
  def claims?(_facts), do: false
end
