# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.StepTypes do
  @moduledoc """
  Adds the AI folder's step types (#259, #260, #261) on `"automation:step_types"`, as an extension
  adds its own: Write with a model (`ai.generate`), Read fields with a model (`ai.extract`), Sort
  with a model (`ai.classify`), Let a model use tools (`ai.agent`) and Compare models
  (`ai.compare`), on the AI shelf (`MishkaAutomation.StepFamily.Ai`). Turning this plugin off takes
  them out of the library; a live version that holds one stops at it, as with any step type that
  is gone.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

  @types [
    MishkaAutomation.AI.StepType.Generate,
    MishkaAutomation.AI.StepType.Extract,
    MishkaAutomation.AI.StepType.Classify,
    MishkaAutomation.AI.StepType.Compare,
    MishkaAutomation.AI.StepType.Agent
  ]

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ @types}}

  def call(data), do: {:reply, data}
end
