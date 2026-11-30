# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation do
  @moduledoc """
  Mishka Automation's Ash domain: workflows, runs, decisions and the rest, as each stage adds them.
  Today: `MishkaAutomation.Workflow` and its published `MishkaAutomation.Version`s. The admin
  pages, the sidebar entry and the install plugin are wired in `MishkaAutomationWeb.Routes` and
  `MishkaAutomationWeb.SidebarMenu`.
  """

  use Ash.Domain, otp_app: :mishka_automation, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Workflow
    resource MishkaAutomation.Version
  end
end
