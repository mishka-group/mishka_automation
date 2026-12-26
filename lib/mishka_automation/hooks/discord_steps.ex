# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.DiscordSteps do
  @moduledoc """
  Adds Discord's step type (`MishkaAutomation.Channels.Discord.SendStep`) to
  `"automation:step_types"`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 67}

  alias MishkaAutomation.Channels.Discord.SendStep
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [SendStep])
end
