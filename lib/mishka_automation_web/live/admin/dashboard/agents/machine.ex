# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Machine do
  @moduledoc """
  One machine a coding agent works on (#71, design board Machine) at `/admin/dashboard/automation/agents/machines/:id`.

  No site has one yet, so every address says that it is not here, with the way back to Coding
  agents. A site whose plugin is off sees that instead.

  ## Test ids

  `automation-agent-machine-page`, `agent-machine-not-here`, `agents-off`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.agents.machine")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Coding
  alias MishkaAutomationWeb.Coding.Parts
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(:page_title, gettext("Machine"))
      |> assign(:on?, Coding.on?(socket.assigns.current_user.site_id))

    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-agent-machine-page">
      <Parts.off :if={!@on?} />
      <RecordPage.not_here
        :if={@on?}
        title={gettext("This machine is not here")}
        text={gettext("It may have been removed, or the address may be wrong.")}
        back={gettext("Back to Coding agents")}
        navigate={Routes.agents_path()}
        testid="agent-machine-not-here"
      />
    </div>
    """
  end
end
