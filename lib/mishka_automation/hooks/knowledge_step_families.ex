# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgeStepFamilies do
  @moduledoc """
  Adds the Knowledge shelf (`MishkaAutomation.StepFamily.Knowledge`, #241) on
  `"automation:step_families"`, after the core's, as an extension adds its family.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_families", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.StepFamily.Knowledge]}}

  def call(data), do: {:reply, data}
end
