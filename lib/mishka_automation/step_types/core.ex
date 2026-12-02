# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Core do
  @moduledoc """
  The step types Mishka Automation ships. They are a fixed list, not a plugin on
  `"automation:step_types"`: mishka_installer takes an event's module out of its lookup while it
  recompiles it, and a call in that moment answers the initial data, so a core step type read
  through the event could vanish for a moment. `MishkaAutomation.StepTypes.all/0` puts these
  first, before every extension's, so a core key always wins over a copy.
  """

  alias MishkaAutomation.StepTypes

  @types [
    StepTypes.Http,
    StepTypes.HealthCheck,
    StepTypes.Delay,
    StepTypes.Condition,
    StepTypes.Approval,
    StepTypes.Question,
    StepTypes.FanOut,
    StepTypes.ForEach,
    StepTypes.Join,
    StepTypes.Caught,
    StepTypes.Recover
  ]

  @doc "The core step type modules."
  @spec types() :: [module()]
  def types, do: @types
end
