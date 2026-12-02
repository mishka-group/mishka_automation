# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index do
  @moduledoc """
  The Settings page (#31) at `/admin/dashboard/automation/settings`: Automation's settings of a site, each part a plugin on the `:section` slot (Track H fills it in). Today it is the page's gate,
  the site pick, its head as the design draws it and one empty panel.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.settings")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.Components

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Settings"))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-settings-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />

      <Components.page_head
        title={gettext("Settings")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings")}
        ]}
      >
        <:sub>
          {gettext(
            "Everything here is for one site. Each part is a plugin, so you can switch one off and the rest keeps working."
          )}
        </:sub>
      </Components.page_head>

      <Components.card testid="automation-settings-page-panel">
        <Components.list_state
          status={:empty}
          title={gettext("Nothing to set yet")}
          text={gettext("The parts of the settings show here, each one a plugin.")}
        />
      </Components.card>
    </div>
    """
  end
end
