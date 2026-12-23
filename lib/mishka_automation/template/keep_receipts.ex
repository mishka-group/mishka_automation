# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.KeepReceipts do
  @moduledoc """
  The need of a template that starts on an agent receipt (`MishkaAutomation.Template.CheckReceipts`):
  the CMS keeps them. A master turns on "Keep agent receipts" in the settings of the CMS; while it
  is off no change is checked, so nothing would start the workflow.
  """

  @behaviour MishkaAutomation.Template.Need

  @impl true
  def connected?(_site_id), do: MishkaCmsCore.Agent.Receipts.on?()

  @impl true
  def path, do: "/admin/dashboard/settings?tab=general"
end
