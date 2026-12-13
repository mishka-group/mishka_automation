# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpKey do
  @moduledoc """
  Holds a new `MishkaAutomation.HubMcp`'s `key` off the hub's own addresses: it may not be the key
  or the address of a tool group in code (`all`, `content`, an extension's), nor the key of
  another MCP of the site (`MishkaAutomation.Hub.Catalog.holder/2`, one hook call; one read of the
  site's MCP of that key when no group in code holds it). The table's `:unique_key` still holds a
  paused one, which the hub does not offer.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group}

  @impl true
  def validate(changeset, _opts, _context) do
    key = Ash.Changeset.get_attribute(changeset, :key)
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)

    case is_binary(key) and is_binary(site_id) and Catalog.holder(site_id, key) do
      %Group{mcp_id: nil} ->
        {:error,
         field: :key,
         message:
           gettext("/mcp/{$key} is one of the hub's own addresses; pick another.", key: key)}

      %Group{} ->
        {:error, field: :key, message: gettext("This site already has an MCP at this address.")}

      _free ->
        :ok
    end
  end
end
