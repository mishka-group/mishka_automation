# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingTemplates do
  @moduledoc """
  The templates of the software factory (#40, #34), added to `"automation:templates"` as an extension
  adds its own (`MishkaAutomation.Template`). Stopping it in the installer takes them out of the
  gallery and off the page Coding agents; workflows made from them stay.
  """
  use MishkaInstaller.Event.Hook, event: "automation:templates", initial: %{priority: 45}

  alias MishkaAutomation.Coding.Template

  @templates [
    Template.IssueToPr,
    Template.PrBabysitter,
    Template.CveWatch,
    Template.PostDeploy,
    Template.Dedupe,
    Template.CheckIssues,
    Template.FlakyTests
  ]

  @impl true
  def call(data), do: {:reply, Map.update(data, :modules, @templates, &(&1 ++ @templates))}
end
