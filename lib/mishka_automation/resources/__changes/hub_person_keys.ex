# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubPersonKeys do
  @moduledoc """
  With `revoke_keys`, taking a person off an MCP's list (`MishkaAutomation.HubMcpPerson :remove`) revokes
  their live keys and agent sign-ins on it in the same transaction, and takes their agents off every
  editor once it is kept (`MishkaAutomation.Resources.Changes.HubLeaveEditors`). Whoever may take a person
  off holds the hub's manage area, which revokes any key of the site.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.HubMcp
  alias MishkaAutomation.Resources.Changes.HubLeaveEditors

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :revoke_keys) do
      true ->
        changeset
        |> Ash.Changeset.after_action(&revoke/2)
        |> HubLeaveEditors.after_commit()

      _kept ->
        changeset
    end
  end

  defp revoke(_changeset, listed) do
    mcp = Ash.get!(HubMcp, listed.mcp_id, tenant: listed.site_id, authorize?: false)
    why = plain("default", gettext_noop("Its person was taken off \"{$name}\""), name: mcp.name)

    case HubLeaveEditors.revoke_clients(mcp, why, listed.user_id) do
      %Ash.BulkResult{status: :success, records: records} ->
        {:ok, HubLeaveEditors.revoked(listed, Enum.map(records || [], & &1.id))}

      %Ash.BulkResult{errors: errors} ->
        {:error, errors}
    end
  end
end
