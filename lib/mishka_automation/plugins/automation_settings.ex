# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.AutomationSettings do
  @moduledoc """
  Gates every setting Automation keeps for a site through the `settings:register` mishka_installer
  hook: one definition with `match: :prefix` over `automation.`, so writing any of them takes
  Automation's settings area (`admin:dashboard:automation:settings`, or its API twin) instead of
  the CMS's own setting area.

  The settings themselves are drawn and saved on Automation's own Settings page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index`): the switch "Automation is on"
  (`MishkaAutomation.Settings.Switch`) and the site's limits (`MishkaAutomation.Settings.SiteLimits`). A prefix
  definition is never seeded, listed or drawn, so they are not drawn a second time on the CMS's
  settings page. Registered in `MishkaAutomation.Application`.
  """

  use MishkaInstaller.Event.Hook, event: "settings:register", initial: %{priority: 45}

  alias MishkaCmsCore.Settings

  @areas ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @impl true
  def call(%{definitions: definitions} = data),
    do: {:reply, %{data | definitions: definitions ++ definitions()}}

  def call(data), do: {:reply, data}

  @doc "Automation's setting definitions: the gate of every `automation.` key."
  @spec definitions() :: [map()]
  def definitions do
    [
      Settings.define("automation.", :string,
        match: :prefix,
        category: "automation",
        source: :plugin,
        permission: @areas
      )
    ]
  end
end
