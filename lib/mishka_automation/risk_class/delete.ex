# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RiskClass.Delete do
  @moduledoc "The core risk class `delete`: removing something for good. It claims every tool whose action deletes (`MishkaAutomation.Tools`, risk `:person`), so a tool no plugin names is still safe."
  use MishkaAutomation.RiskClass,
    key: "delete",
    label: "Delete",
    summary: "Removing a site, a user, a page or a file for good."

  @impl true
  def claims?(%{tool: %{risk: :person}}), do: true
  def claims?(_facts), do: false
end
