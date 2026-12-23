# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgeStepTypes do
  @moduledoc """
  Adds Knowledge's step types (#241, #317) on `"automation:step_types"`, as an extension adds its
  own: Search Knowledge (`MishkaAutomation.StepType.KnowledgeSearch`), Read a file
  (`MishkaAutomation.StepType.KnowledgeReadFile`) and Keep a note
  (`MishkaAutomation.StepType.KnowledgeSave`). Turning this plugin off takes them out of the
  library; a live version that holds one stops at it, as with any step type that is gone.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

  alias MishkaAutomation.Plugins

  @types [
    MishkaAutomation.StepType.KnowledgeSearch,
    MishkaAutomation.StepType.KnowledgeReadFile,
    MishkaAutomation.StepType.KnowledgeSave
  ]

  @impl true
  def call(data), do: Plugins.append(data, :modules, @types)
end
