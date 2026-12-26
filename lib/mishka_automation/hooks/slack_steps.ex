# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SlackSteps do
  @moduledoc """
  Adds Slack's step type (`MishkaAutomation.Channels.Slack.SendStep`) to
  `"automation:step_types"`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 66}

  alias MishkaAutomation.Channels.Slack.SendStep
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [SendStep])
end
