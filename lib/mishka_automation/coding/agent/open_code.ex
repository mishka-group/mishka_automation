# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Agent.OpenCode do
  @moduledoc "OpenCode, started by a person, or by a runner."
  use MishkaAutomation.Coding.Agent,
    key: "opencode",
    label: "OpenCode",
    summary: "Runs with any model you connected.",
    icon: "bolt",
    tone: :a,
    ways: [:pull, :push],
    least_version: "2.2.6"

  @impl true
  defdelegate connect(setup), to: MishkaAutomation.Hooks.HubConnect, as: :opencode
end
