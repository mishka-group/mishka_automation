# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index do
  @moduledoc """
  The Decisions page (#30) at `/admin/dashboard/automation/decisions`: the cards runs wait on (Track D fills it in). Today it is the page's gate,
  the site pick, its head as the design draws it and one empty panel.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.decisions")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.Components

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Decisions"))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="decisions-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />

      <Components.page_head
        title={gettext("Decisions")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Decisions")}
        ]}
      >
        <:sub>
          {gettext(
            "When a run needs a person it stops here. A card is never answered by an agent, and nothing runs while it waits."
          )}
        </:sub>
      </Components.page_head>

      <Components.card testid="decisions-page-panel">
        <Components.list_state
          status={:empty}
          title={gettext("Nothing waits for a person")}
          text={gettext("When a run asks a person, its card shows here.")}
        />
      </Components.card>
    </div>
    """
  end
end
