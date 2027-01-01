# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.VersionReads do
  @moduledoc """
  What the view `:cards` of the versions table (`MishkaAutomation.Resources.Fragments.VersionTable`)
  reads: `:cards`, on the site of its workflow. A master reads it on that site too (the mount's
  hidden `site` filter), as what a version changed is read within one site.
  """

  use MishkaGervaz.Table.Web.DataLoader.TenantResolver

  def get_tenant(%{static: %{view: :cards}, master_user?: true, filter_values: %{site: site}}),
    do: site

  def get_tenant(state), do: super(state)

  def get_read_action(%{static: %{view: :cards}}), do: :cards
  def get_read_action(state), do: super(state)
end
