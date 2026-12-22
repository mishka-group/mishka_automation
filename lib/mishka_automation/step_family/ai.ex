# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Ai do
  @moduledoc "The core step family `ai`: steps a model or an agent does."
  use MishkaAutomation.StepFamily,
    key: "ai",
    label: "AI",
    summary: "Steps a model or an agent does.",
    tone: :ai

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def member?(%{kind: kind}), do: kind in [:ai, :agent]

  # TODO: drop the Coding agent tile once coding agents bring their own step type
  @impl true
  def later,
    do: [
      %{
        key: "coding_agent",
        label: gettext("Coding agent"),
        line: gettext("This step cannot be added yet: it comes with coding agents."),
        icon: "code",
        before: "ai.compare"
      }
    ]
end
