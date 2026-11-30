# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Application do
  @moduledoc """
  Mishka Automation's OTP application. It supervises the mishka_installer plugins the extension
  ships, each of which registers on its event when it starts, and the dynamic supervisor the
  engine's Jido instance runs under once it is first needed (`MishkaAutomation.Engine`).
  """

  use Application

  # The entry in the admin sidebar and every admin page's gate (`sidebar:menus`).
  @sidebar_menus [MishkaAutomationWeb.SidebarMenu]

  # Setting Automation up on a site: its permission names (`installer:extension:install`).
  @provision [MishkaAutomation.Provision]

  # The core's step types (`automation:step_types`, `MishkaAutomation.StepTypes`).
  @step_types [MishkaAutomation.StepTypes.Core]

  @doc """
  Every mishka_installer plugin this extension ships, all of which `start/2` supervises. A plugin
  left out of it never registers, so the event it listens on never reaches it.
  """
  @spec plugins() :: [module()]
  def plugins, do: @provision ++ @sidebar_menus ++ @step_types

  @impl true
  def start(_type, _args) do
    children = [
      {DynamicSupervisor, name: MishkaAutomation.Engine.Instances, strategy: :one_for_one}
      | plugins()
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: MishkaAutomation.Supervisor)
  end
end
