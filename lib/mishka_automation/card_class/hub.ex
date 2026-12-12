# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CardClass.Hub do
  @moduledoc """
  The core card class `hub`: an agent's MCP hub call of a tool that asks first on the site
  (`MishkaAutomation.Hub.Call`). It claims no step's card: only the hub opens one.
  """
  use MishkaAutomation.CardClass,
    key: "hub",
    label: "Agent call",
    summary: "An agent asks to use a tool as you.",
    tone: :indigo

  @impl true
  def claims?(_facts), do: false
end
