# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotSteps do
  @moduledoc """
  The step type of the teams of bots on `"automation:step_types"`: "Give to a team"
  (`MishkaAutomation.Bots.Step.GiveToTeam`), on the AI shelf after Agent.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 61}

  alias MishkaAutomation.Bots.Step.GiveToTeam
  alias MishkaAutomation.Plugins

  @before "ai.compare"

  @impl true
  def call(%{modules: modules} = data) do
    {ahead, after_it} = Enum.split_while(modules, &(Plugins.key(&1) != @before))
    {:reply, %{data | modules: ahead ++ [GiveToTeam | after_it]}}
  end

  def call(data), do: {:reply, data}
end
