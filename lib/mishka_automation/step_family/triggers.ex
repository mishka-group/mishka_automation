# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Triggers do
  @moduledoc "The core step family `triggers`: what starts a run. It holds the step types whose kind is a trigger's."
  use MishkaAutomation.StepFamily,
    key: "triggers",
    label: "Triggers",
    summary: "What starts a run.",
    tone: :trigger

  @impl true
  def member?(%{key: "trigger." <> _rest}), do: true
  def member?(_info), do: false
end
