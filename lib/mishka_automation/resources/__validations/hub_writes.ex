# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubWrites do
  @moduledoc """
  Lets an MCP hub client change things (`read_only: false`) only when the person who makes or
  rescopes it is a master or staff of the client's site (`MishkaAutomation.Hub.Caller.staff_of?/2`:
  holds anything under `admin:dashboard`). Anyone else, and no actor, gets a read-only client.

  The client is still capped by its person: every call runs as that person on that one site
  (`MishkaAutomation.Hub.Call`), so a key never does more than they hold.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Caller

  @impl true
  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :read_only) do
      false ->
        if Caller.staff_of?(context.actor, site_id(changeset)),
          do: :ok,
          else:
            {:error,
             field: :read_only,
             message: gettext("Only staff of this site may make a key that changes things.")}

      _read_only ->
        :ok
    end
  end

  defp site_id(changeset),
    do: Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant
end
