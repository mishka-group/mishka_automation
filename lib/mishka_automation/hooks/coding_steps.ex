# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingSteps do
  @moduledoc """
  The step type of the coding agents on `"automation:step_types"`: Coding agent
  (`MishkaAutomation.Coding.Step.Session`), on the AI shelf between Agent and Compare models.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 60}

  alias MishkaAutomation.Coding.Step.Session
  alias MishkaAutomation.Plugins

  @before "ai.compare"

  @impl true
  def call(%{modules: modules} = data) do
    {ahead, after_it} = Enum.split_while(modules, &(Plugins.key(&1) != @before))
    {:reply, %{data | modules: ahead ++ [Session | after_it]}}
  end

  def call(data), do: {:reply, data}
end
