# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubOnSite do
  @moduledoc """
  Refuses an MCP hub client on a site where the hub is not open: Automation not installed,
  switched off in the installer or by its own switch (`MishkaAutomation.Hub.Auth.open?/1`,
  owner 2026-12-12: a site needs Automation for its users to get MCP keys).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)

    case is_binary(site_id) and MishkaAutomation.Hub.Auth.open?(site_id) do
      true ->
        :ok

      false ->
        {:error,
         message: gettext("Automation is not on for this site, so it has no MCP hub keys.")}
    end
  end
end
