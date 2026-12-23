# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team do
  @moduledoc """
  One team of bots (#58, design board Team) at `/admin/dashboard/automation/bots/teams/:id`.

  No site has a team yet, so every address says that it is not here, with the way back to the list.

  ## Test ids

  `automation-team-page`, `team-not-here`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.team")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, :page_title, gettext("Team"))}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-team-page">
      <RecordPage.not_here
        title={gettext("This team is not here")}
        text={gettext("It may have been deleted, or the address may be wrong.")}
        back={gettext("Back to Bots")}
        navigate={Routes.bots_path()}
        testid="team-not-here"
      />
    </div>
    """
  end
end
