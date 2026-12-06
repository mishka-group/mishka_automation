# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index do
  @moduledoc """
  The Automation dashboard at `/admin/dashboard/automation`, the page the sidebar entry opens. It
  is drawn with the design's shared pieces (`MishkaAutomationWeb.Components`), with a "Templates"
  button in its head that opens the gallery. Today it says that no workflow exists yet; the Overview board (#27) fills it once workflows and runs are real.
  """

  use MishkaCmsCore.ExtensionLiveView

  alias MishkaAutomationWeb.{Components, Routes}

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation")}}
  )

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Automation"))}
  end
end
