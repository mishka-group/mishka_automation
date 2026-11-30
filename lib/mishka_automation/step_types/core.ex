# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Core do
  @moduledoc """
  The step types Mishka Automation ships, registered on `"automation:step_types"` before any
  extension's (priority 10), so a core key always wins over a copy.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 10}

  alias MishkaAutomation.StepTypes

  @types [
    StepTypes.Http,
    StepTypes.HealthCheck,
    StepTypes.Delay,
    StepTypes.Condition,
    StepTypes.Approval,
    StepTypes.Question
  ]

  @doc "The core step type modules."
  @spec types() :: [module()]
  def types, do: @types

  @impl true
  def call(%{types: types} = data), do: {:reply, %{data | types: @types ++ types}}
end
