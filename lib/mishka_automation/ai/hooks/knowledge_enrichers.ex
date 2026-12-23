# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.KnowledgeEnrichers do
  @moduledoc """
  Adds the model's enricher (`MishkaAutomation.AI.Enricher.CapturedNote`, #312) on
  `"knowledge:enrichers"`, as an extension adds its own. Its priority is 90, so it runs after the
  core's and after the extensions': a text one of them says is private is not sent. Stopping it in
  the installer leaves every captured note with its first lines.
  """
  use MishkaInstaller.Event.Hook, event: "knowledge:enrichers", initial: %{priority: 90}

  alias MishkaAutomation.AI.Enricher.CapturedNote
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [CapturedNote])
end
