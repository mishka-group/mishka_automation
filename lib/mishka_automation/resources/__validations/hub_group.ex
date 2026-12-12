# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubGroup do
  @moduledoc """
  Holds an MCP hub client's `group` to a tool group the hub has
  (`MishkaAutomation.Hub.Catalog.group/1`).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    group = Ash.Changeset.get_attribute(changeset, :group)

    case is_binary(group) and MishkaAutomation.Hub.Catalog.group(group) do
      %MishkaAutomation.Hub.Group{} ->
        :ok

      _none ->
        {:error, field: :group, message: gettext("The hub has no tool group of this name.")}
    end
  end
end
