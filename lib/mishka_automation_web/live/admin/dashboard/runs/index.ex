# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index do
  @moduledoc """
  The Runs page (#29) at `/admin/dashboard/automation/runs`: every run of the site, newest first (Track A fills it in). Today it is the page's gate,
  the site pick, its head as the design draws it and one empty panel.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.runs")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.Components

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Runs"))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="runs-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />

      <Components.page_head
        title={gettext("Runs")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Workflows"), navigate: "/admin/dashboard/automation/workflows"},
          %{label: gettext("Runs")}
        ]}
      >
        <:sub>
          {gettext(
            "Every run of every workflow on this site. The newest are first, and running ones move while you watch. Press a run to open its record."
          )}
        </:sub>
      </Components.page_head>

      <Components.card testid="runs-page-panel">
        <Components.list_state
          status={:empty}
          title={gettext("No run yet")}
          text={gettext("Runs show here as they start, the newest first.")}
        />
      </Components.card>
    </div>
    """
  end
end
