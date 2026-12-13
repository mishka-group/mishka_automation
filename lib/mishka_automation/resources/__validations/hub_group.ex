# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubGroup do
  @moduledoc """
  Holds an MCP hub client's or outside server's `group` to a tool group the hub has on the row's
  own site (`MishkaAutomation.Hub.Catalog.group/2`): a group in code, read from nothing, or a live
  MCP the site made (`MishkaAutomation.HubMcp`, one read of its row). A paused MCP takes no new
  key until it is resumed.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group}

  @impl true
  def validate(changeset, _opts, _context) do
    group = Ash.Changeset.get_attribute(changeset, :group)
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

    case is_binary(group) and Catalog.group(site_id, group) do
      %Group{} ->
        :ok

      _none ->
        {:error, field: :group, message: gettext("The hub has no tool group of this name.")}
    end
  end
end
