# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TelegramChat do
  @moduledoc """
  Adds Telegram (`MishkaAutomation.Channels.Telegram`) to the chat platforms
  (`"automation:channel:platforms"`).
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:platforms", initial: %{priority: 20}

  alias MishkaAutomation.Channels.Telegram
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [Telegram])
end
