# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Skills do
  @moduledoc """
  The skills the AI folder ships, added to `"automation:skills"` as a plugin adds its own
  (`MishkaAutomation.Skills`): `MishkaAutomation.AI.Skill.BlogPost` and
  `MishkaAutomation.AI.Skill.BuildingWorkflow`, the assistant's. Stopping it in the installer
  takes them away, and a step that names one then fails with a sentence, unless the site keeps a
  skill of that name.
  """
  use MishkaInstaller.Event.Hook, event: "automation:skills", initial: %{priority: 50}

  alias MishkaAutomation.AI.Skill.{BlogPost, BuildingWorkflow}

  @impl true
  def call(%{skills: skills} = data) when is_list(skills),
    do: {:reply, %{data | skills: skills ++ [BlogPost, BuildingWorkflow]}}

  def call(data), do: {:reply, data}
end
