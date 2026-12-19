# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubMcpRemove do
  @moduledoc """
  What removing an MCP takes with it (`MishkaAutomation.HubMcp :remove`): every live key and
  agent sign-in of its address (`MishkaAutomation.HubClient`s of its site whose `group` is its key)
  is revoked with the reason "Its MCP was removed", in the same transaction and through the
  client's own `:revoke`, so an agent's refresh tokens end too; their agents leave every editor once
  the removal is kept (`MishkaAutomation.Resources.Changes.HubLeaveEditors.after_commit/1`). Its list of people goes with the
  row (the table's `on_delete`); the call log keeps the MCP's name.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :mcp_removed]` (`event/0`) once the row is gone, with the
      measurement `:revoked` (the clients revoked) and the metadata `:site_id`, `:mcp_id` and
      `:key`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Resources.Changes.HubLeaveEditors

  @event [:mishka_cms, :automation_hub, :mcp_removed]

  @doc "The telemetry event of a removed MCP, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @impl true
  def change(changeset, _opts, _context) do
    why = Ash.Changeset.get_argument(changeset, :why)

    changeset
    |> Ash.Changeset.after_action(fn _changeset, mcp -> revoked(mcp, why) end)
    |> HubLeaveEditors.after_commit()
  end

  defp revoked(mcp, why) do
    reason = plain("default", gettext_noop("Its MCP was removed: {$why}"), why: why)

    result =
      HubClient
      |> Ash.Query.filter(group == ^mcp.key and is_nil(revoked_at))
      |> Ash.bulk_update(:revoke, %{why: String.slice(reason, 0, 300)},
        authorize?: false,
        tenant: mcp.site_id,
        context: HubLeaveEditors.by_caller(),
        strategy: [:stream],
        return_records?: true,
        return_errors?: true
      )

    case result do
      %Ash.BulkResult{status: :success, records: records} ->
        :telemetry.execute(@event, %{revoked: length(records || [])}, %{
          site_id: mcp.site_id,
          mcp_id: mcp.id,
          key: mcp.key
        })

        {:ok, HubLeaveEditors.revoked(mcp, Enum.map(records || [], & &1.id))}

      %Ash.BulkResult{errors: errors} ->
        {:error, errors}
    end
  end
end
