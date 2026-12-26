# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TelegramSteps do
  @moduledoc """
  Adds Telegram's step type (`MishkaAutomation.Channels.Telegram.SendStep`) to
  `"automation:step_types"`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 65}

  alias MishkaAutomation.Channels.Telegram.SendStep
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [SendStep])
end
