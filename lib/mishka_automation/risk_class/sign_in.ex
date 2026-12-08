# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RiskClass.SignIn do
  @moduledoc ~s(The core risk class `sign_in`. It claims no tool by itself: a step type or a plugin of `"automation:tool_risks"` names it.)
  use MishkaAutomation.RiskClass,
    key: "sign_in",
    label: "Sign-in",
    summary: "Anything that reads or changes a password, a session or a way to sign in."

  @impl true
  def claims?(_facts), do: false
end
