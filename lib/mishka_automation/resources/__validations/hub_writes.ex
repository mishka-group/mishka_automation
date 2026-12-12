# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubWrites do
  @moduledoc """
  Lets only a master make an MCP hub client that may change something (`read_only: false`); any
  other client stays read only.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, context) do
    case {Ash.Changeset.get_attribute(changeset, :read_only), context.actor} do
      {false, %{site_id: site_id}} when not is_nil(site_id) ->
        {:error,
         field: :read_only, message: gettext("Only a master may make a key that changes things.")}

      {false, nil} ->
        {:error,
         field: :read_only, message: gettext("Only a master may make a key that changes things.")}

      _read_only_or_master ->
        :ok
    end
  end
end
