# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Agent.Codex do
  @moduledoc "Codex, started by a person, or by a runner."
  use MishkaAutomation.Coding.Agent,
    key: "codex",
    label: "Codex",
    summary: "Good at small, exact changes.",
    icon: "code",
    tone: :b,
    ways: [:pull, :push],
    maker: "openai",
    least_version: "0.180.0"

  @impl true
  defdelegate connect(setup), to: MishkaAutomation.Hooks.HubConnect, as: :codex
end
