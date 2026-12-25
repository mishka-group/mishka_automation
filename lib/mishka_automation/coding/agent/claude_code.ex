# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Agent.ClaudeCode do
  @moduledoc "Claude Code: started by a person, or by a runner."
  use MishkaAutomation.Coding.Agent,
    key: "claude_code",
    label: "Claude Code",
    summary: "Good at reading a large code base.",
    icon: "spark",
    tone: :l,
    ways: [:pull, :push],
    maker: "anthropic",
    least_version: "2.1.352"

  @impl true
  defdelegate connect(setup), to: MishkaAutomation.Hooks.HubConnect, as: :claude_code
end
