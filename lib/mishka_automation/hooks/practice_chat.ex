# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PracticeChat do
  @moduledoc """
  Adds the practice chat (`MishkaAutomation.Channels.Practice`) to the chat platforms
  (`"automation:channel:platforms"`) of a development site. A production build gets nothing.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:platforms", initial: %{priority: 90}

  alias MishkaAutomation.Channels.Practice
  alias MishkaAutomation.Plugins
  alias MishkaCmsCore.Install.Seeds

  @impl true
  def call(data) do
    if Seeds.production_build?(),
      do: {:reply, data},
      else: Plugins.append(data, :modules, [Practice])
  end
end
