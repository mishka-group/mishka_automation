# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.StepTypes do
  @moduledoc """
  Adds the AI folder's one-call step types (#259) on `"automation:step_types"`, as an extension
  adds its own: Write with a model (`ai.generate`), Read fields with a model (`ai.extract`) and
  Sort with a model (`ai.classify`), on the AI shelf (`MishkaAutomation.StepFamily.Ai`). Turning
  this plugin off takes the three out of the library; a live version that holds one stops at it,
  as with any step type that is gone.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

  @types [
    MishkaAutomation.AI.StepType.Generate,
    MishkaAutomation.AI.StepType.Extract,
    MishkaAutomation.AI.StepType.Classify
  ]

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ @types}}

  def call(data), do: {:reply, data}
end
