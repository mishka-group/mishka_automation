# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SlackChat do
  @moduledoc """
  Adds Slack (`MishkaAutomation.Channels.Slack`) to the chat platforms
  (`"automation:channel:platforms"`).
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:platforms", initial: %{priority: 21}

  alias MishkaAutomation.Channels.Slack
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [Slack])
end
