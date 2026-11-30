# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Application do
  @moduledoc """
  Mishka Automation's OTP application. It supervises the mishka_installer plugins the extension
  ships; each one registers on its event when it starts.
  """

  use Application

  # The entry in the admin sidebar and every admin page's gate (`sidebar:menus`).
  @sidebar_menus [MishkaAutomationWeb.SidebarMenu]

  @doc """
  Every mishka_installer plugin this extension ships, all of which `start/2` supervises. A plugin
  left out of it never registers, so the event it listens on never reaches it.
  """
  @spec plugins() :: [module()]
  def plugins, do: @sidebar_menus

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(plugins(), strategy: :one_for_one, name: MishkaAutomation.Supervisor)
  end
end
