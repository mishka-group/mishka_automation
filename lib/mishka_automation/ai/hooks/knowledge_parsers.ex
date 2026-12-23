# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.KnowledgeParsers do
  @moduledoc """
  Adds the parser of recordings (`MishkaAutomation.AI.Parser.Recording`, #316) on
  `"knowledge:parsers"`, as an extension adds its own. Its priority is 90, so an extension's parser
  of the same media types is read first. Stopping it in the installer takes "Model for voice notes"
  off Settings, and Capture refuses a recording.
  """
  use MishkaInstaller.Event.Hook, event: "knowledge:parsers", initial: %{priority: 90}

  alias MishkaAutomation.AI.Parser.Recording
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [Recording])
end
