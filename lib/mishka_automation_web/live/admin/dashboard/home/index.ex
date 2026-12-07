# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index do
  @moduledoc """
  The Automation dashboard at `/admin/dashboard/automation`, the page the sidebar entry opens. It
  is drawn with the design's shared pieces (`MishkaAutomationWeb.Components`), with a "Templates"
  button in its head that opens the gallery.

  Until the Overview board (#27) fills it, it says how many workflows the person sees and how many
  of them are drafts, with a link to Workflows, or "No workflow yet" when there are none. The count
  is one aggregate read (`MishkaAutomation.Workflow.Page.Lanes.totals/1`) after the page connects
  (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`): one site's for a site user or a master with one site
  picked, every site's for a master on All sites (`MishkaCmsCore.Accounts.AdminSite`).
  """

  use MishkaCmsCore.ExtensionLiveView

  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.Panel

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(:page_title, gettext("Automation"))
      |> Panel.read(:totals, fn -> Lanes.totals(user) end)

    {:ok, new_socket}
  end
end
