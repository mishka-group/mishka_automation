# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Templates.Index do
  @moduledoc """
  The Templates page (#34) at `/admin/dashboard/automation/templates`: the ready workflows to start from (Track F fills it in). Today it is the page's gate,
  the site pick, its head as the design draws it and one empty panel.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.templates")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.Components

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Templates"))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="templates-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />

      <Components.page_head
        title={gettext("Templates")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Workflows"), navigate: "/admin/dashboard/automation/workflows"},
          %{label: gettext("Templates")}
        ]}
      >
        <:sub>
          {gettext(
            "Pick a ready workflow, connect what it needs, answer a short form and try it once. No code."
          )}
        </:sub>
      </Components.page_head>

      <Components.card testid="templates-page-panel">
        <Components.list_state
          status={:empty}
          title={gettext("No template yet")}
          text={gettext("Ready workflows to start from show here.")}
        />
      </Components.card>
    </div>
    """
  end
end
