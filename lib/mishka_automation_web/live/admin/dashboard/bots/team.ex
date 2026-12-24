# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team do
  @moduledoc """
  One team of bots (#58, design board Team) at `/admin/dashboard/automation/bots/teams` and
  `/admin/dashboard/automation/bots/teams/:id`. Nobody has begun it: every address draws the empty
  page (`MishkaAutomationWeb.Components.unbuilt_page/1`).

  ## Test ids

  `automation-team-page`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.team")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomationWeb.{Components, Routes}

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, :page_title, gettext("Team"))}

  @impl true
  def render(assigns) do
    ~H"""
    <Components.unbuilt_page
      title={gettext("Team")}
      text={
        gettext(
          "A few bots with one job, one mailbox, one budget and a lead, and what waits in the mailbox."
        )
      }
      crumbs={[
        %{label: gettext("Automation"), navigate: Routes.overview_path()},
        %{label: gettext("Bots"), navigate: Routes.bots_path()},
        %{label: gettext("Team")}
      ]}
      page={__MODULE__}
      user={@current_user}
      nonce={assigns[:csp_nonce]}
      counts={assigns[:sidebar_counts]}
      testid="automation-team-page"
    />
    """
  end
end
